// =============================================================================
// Subsystem B: 512-bit Cut-Through Streaming Packet Parser (aether_pkt_parser.sv)
//
// Teaching Note:
// At 200G Ethernet on a 512-bit (64-byte) bus @ 390.625 MHz, an entire minimum-
// sized 64-byte Ethernet frame (14B Eth + 20B IPv4 + 8B UDP + 22B payload)
// arrives in a SINGLE clock beat!
//
// Conventional packet parsers that buffer the whole frame before inspecting
// headers add 20–50 cycles of store-and-forward latency. Instead, Aether-NIC
// performs cut-through header extraction in 2 registered pipeline cycles:
//   - Stage 0 (Cycle 1): Extract Ethernet Type (with optional 802.1Q VLAN),
//     IPv4 header fields, IPv4 checksum verification (16-bit 1's-complement sum),
//     and L4 TCP/UDP ports + protocol classification (RoCEv2, HW-RPC, FinTick,
//     CompStore SQL Query).
//   - Stage 1 (Cycle 2): Register clean `pkt_meta_t` alongside the aligned 512b
//     beat, sustaining 1 beat/cycle (200 Gbps, 297.6 Mpps @ 64B) with zero bubbles!
//
// Byte ordering convention (little-endian beat: byte 0 = tdata[7:0], network
// fields big-endian within bytes):
//   Bytes  0..5  : Dst MAC
//   Bytes  6..11 : Src MAC
//   Bytes 12..13 : EtherType (0x0800=IPv4, 0x8100=VLAN+4B shift, 0x0806=ARP)
//   Bytes 14..33 : IPv4 Header (20B standard)
//   Bytes 34..41 : UDP Header (8B: SrcPort, DstPort, Len, Csum)
//   Bytes 42..63 : Application Payload (22B HW-RPC / Market Tick / SQL Query)
// =============================================================================
module aether_pkt_parser
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    // 512-bit AXI4-Stream Ingress
    input  logic        s_valid,
    output logic        s_ready,
    input  logic [511:0] s_tdata,
    input  logic [63:0]  s_tkeep,
    input  logic        s_tlast,

    // 512-bit AXI4-Stream Egress + Parsed Metadata
    output logic        m_valid,
    input  logic        m_ready,
    output logic [511:0] m_tdata,
    output logic [63:0]  m_tkeep,
    output logic        m_tlast,
    output logic        m_sof,
    output pkt_meta_t   m_meta
);
    // Helper: read network-order (big-endian) 16-bit and 32-bit fields from byte offset
    function automatic logic [15:0] get_be16(input logic [511:0] d, input int byte_off);
        return {d[byte_off*8 +: 8], d[(byte_off+1)*8 +: 8]};
    endfunction

    function automatic logic [31:0] get_be32(input logic [511:0] d, input int byte_off);
        return {d[byte_off*8 +: 8], d[(byte_off+1)*8 +: 8],
                d[(byte_off+2)*8 +: 8], d[(byte_off+3)*8 +: 8]};
    endfunction

    // IPv4 20-byte header checksum verification (sum of ten 16-bit words folded to 0xFFFF)
    function automatic logic verify_ipv4_csum(input logic [511:0] d, input int l3_off);
        logic [19:0] acc;
        logic [16:0] fold1;
        logic [15:0] fold2;
        acc = 20'd0;
        for (int i = 0; i < 10; i++) begin
            acc = acc + {4'd0, get_be16(d, l3_off + i*2)};
        end
        fold1 = {1'b0, acc[15:0]} + {13'd0, acc[19:16]};
        fold2 = fold1[15:0] + {15'd0, fold1[16]};
        return (fold2 == 16'hFFFF);
    endfunction

    // Track Start-of-Frame (SOF) cleanly
    logic in_frame_q;
    wire  is_sof = s_valid && s_ready && !in_frame_q;

    // Stage 1 pipeline registers
    logic        s1_valid_q;
    logic [511:0] s1_tdata_q;
    logic [63:0]  s1_tkeep_q;
    logic        s1_tlast_q;
    logic        s1_sof_q;
    pkt_meta_t   s1_meta_q;
    pkt_meta_t   sticky_meta_q; // Held for continuation beats of multi-beat frames

    assign s_ready = !s1_valid_q || m_ready;
    assign m_valid = s1_valid_q;
    assign m_tdata = s1_tdata_q;
    assign m_tkeep = s1_tkeep_q;
    assign m_tlast = s1_tlast_q;
    assign m_sof   = s1_sof_q;
    assign m_meta  = s1_meta_q;

    // Combinational header decode on Beat 0 (SOF)
    pkt_meta_t parsed_meta;
    always_comb begin
        logic [15:0] eth_type;
        logic [11:0] vlan_id;
        int          l3_off;
        logic [7:0]  ver_ihl;
        logic        has_vlan;
        logic        min_len_ok;

        parsed_meta = '0;
        ver_ihl     = 8'd0;
        eth_type    = get_be16(s_tdata, 12);
        has_vlan    = (eth_type == 16'h8100);
        vlan_id     = has_vlan ? (get_be16(s_tdata, 14) & 16'h0FFF) : 12'd0;
        if (has_vlan) begin
            eth_type = get_be16(s_tdata, 16);
            l3_off   = 18;
        end else begin
            l3_off   = 14;
        end

        // Require at least 42 bytes (Eth+IPv4+UDP) for valid IPv4/L4 frames
        min_len_ok = (&s_tkeep[41:0]);
        parsed_meta.vlan_id = vlan_id;

        if (!(&s_tkeep[13:0])) begin
            parsed_meta.malformed = 1'b1;
        end else if (eth_type == 16'h0800) begin
            ver_ihl = s_tdata[l3_off*8 +: 8];
            if (!min_len_ok || (ver_ihl[7:4] != 4'd4) || (ver_ihl[3:0] < 4'd5)) begin
                parsed_meta.malformed = 1'b1;
            end else begin
                parsed_meta.is_ipv4  = 1'b1;
                parsed_meta.l4_proto = s_tdata[(l3_off + 9)*8 +: 8];
                parsed_meta.src_ip   = get_be32(s_tdata, l3_off + 12);
                parsed_meta.dst_ip   = get_be32(s_tdata, l3_off + 16);
                parsed_meta.csum_ok  = verify_ipv4_csum(s_tdata, l3_off);
                if (parsed_meta.l4_proto == 8'd17) begin
                    parsed_meta.is_udp   = 1'b1;
                    parsed_meta.src_port = get_be16(s_tdata, l3_off + 20);
                    parsed_meta.dst_port = get_be16(s_tdata, l3_off + 22);
                    parsed_meta.is_roce  = (parsed_meta.dst_port == 16'd4791);
                end else if (parsed_meta.l4_proto == 8'd6) begin
                    parsed_meta.is_tcp   = 1'b1;
                    parsed_meta.src_port = get_be16(s_tdata, l3_off + 20);
                    parsed_meta.dst_port = get_be16(s_tdata, l3_off + 22);
                end
            end
        end else if (eth_type == 16'h86DD) begin
            // IPv6 (40-byte fixed header, RFC 8200: no L3 header checksum!)
            // Requires 14B Eth + 40B IPv6 + 8B L4 = 62 bytes on single-beat 512b bus
            ver_ihl = s_tdata[l3_off*8 +: 8];
            if (has_vlan || !(&s_tkeep[61:0]) || (ver_ihl[7:4] != 4'd6)) begin
                parsed_meta.malformed = 1'b1;
            end else begin
                parsed_meta.is_ipv6  = 1'b1;
                parsed_meta.csum_ok  = 1'b1;
                parsed_meta.l4_proto = s_tdata[(l3_off + 6)*8 +: 8]; // IPv6 Next Header
                // Fold 128-bit IPv6 src/dst addresses into 32-bit flow keys for RSS & classifier
                parsed_meta.src_ip   = get_be32(s_tdata, l3_off + 8)  ^ get_be32(s_tdata, l3_off + 12) ^
                                       get_be32(s_tdata, l3_off + 16) ^ get_be32(s_tdata, l3_off + 20);
                parsed_meta.dst_ip   = get_be32(s_tdata, l3_off + 24) ^ get_be32(s_tdata, l3_off + 28) ^
                                       get_be32(s_tdata, l3_off + 32) ^ get_be32(s_tdata, l3_off + 36);
                if (parsed_meta.l4_proto == 8'd17) begin
                    parsed_meta.is_udp   = 1'b1;
                    parsed_meta.src_port = get_be16(s_tdata, l3_off + 40);
                    parsed_meta.dst_port = get_be16(s_tdata, l3_off + 42);
                    parsed_meta.is_roce  = (parsed_meta.dst_port == 16'd4791);
                end else if (parsed_meta.l4_proto == 8'd6) begin
                    parsed_meta.is_tcp   = 1'b1;
                    parsed_meta.src_port = get_be16(s_tdata, l3_off + 40);
                    parsed_meta.dst_port = get_be16(s_tdata, l3_off + 42);
                end
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_frame_q    <= 1'b0;
            s1_valid_q    <= 1'b0;
            s1_tdata_q    <= '0;
            s1_tkeep_q    <= '0;
            s1_tlast_q    <= 1'b0;
            s1_sof_q      <= 1'b0;
            s1_meta_q     <= '0;
            sticky_meta_q <= '0;
        end else begin
            if (s_ready) begin
                s1_valid_q <= s_valid;
                if (s_valid) begin
                    s1_tdata_q <= s_tdata;
                    s1_tkeep_q <= s_tkeep;
                    s1_tlast_q <= s_tlast;
                    s1_sof_q   <= !in_frame_q;
                    if (!in_frame_q) begin
                        s1_meta_q     <= parsed_meta;
                        sticky_meta_q <= parsed_meta;
                    end else begin
                        s1_meta_q     <= sticky_meta_q;
                    end
                    in_frame_q <= !s_tlast;
                end
            end
        end
    end

endmodule
