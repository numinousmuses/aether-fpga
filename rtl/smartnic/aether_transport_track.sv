// =============================================================================
// Subsystem B: Hardware RoCEv2 PSN / TCP SEQ Connection Tracker
// (aether_transport_track.sv)
//
// Teaching Note:
// Conventional RDMA/TCP NICs bounce out-of-order or duplicate packets to host
// software (or burn tens of thousands of LUTs on full stateful TOE).
// Aether-NIC implements a compact, wire-speed 1-cycle hardware sequence tracker
// using reset-free distributed LUTRAM:
//   - Tracks 16 active flows indexed by folded 4-tuple hash
//   - Verifies incoming RoCEv2 BTH 24-bit PSN (or TCP 32-bit SEQ) in 1 cycle
//   - Automatically learns new flows on first packet, advances expected sequence
//     on exact match, and flags out-of-order/duplicate packets without stalling
//     the 512-bit 200G cut-through datapath!
// =============================================================================
module aether_transport_track
    import aether_pkg::*;
#(
    parameter int N_FLOWS = 16
) (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        pkt_valid_i,
    input  logic        is_roce_i,
    input  logic        is_tcp_i,
    input  logic [31:0] src_ip_i,
    input  logic [31:0] dst_ip_i,
    input  logic [15:0] src_port_i,
    input  logic [15:0] dst_port_i,
    input  logic [31:0] pkt_seq_i,     // RoCEv2 24b PSN (zero-ext) or TCP 32b SEQ
    input  logic [31:0] seq_inc_i,     // +1 for RoCEv2 PSN, payload_len (or 1) for TCP

    output logic        ooo_flag_o,    // 1 = out-of-order / duplicate detected
    output logic [63:0] stat_in_order_o,
    output logic [63:0] stat_ooo_o
);
    localparam int IDX_W = $clog2(N_FLOWS);

    // Reset-free distributed LUTRAM for flow tag & expected sequence number
    (* ram_style = "distributed" *) logic [31:0] flow_tag_ram [0:N_FLOWS-1];
    (* ram_style = "distributed" *) logic [31:0] exp_seq_ram  [0:N_FLOWS-1];
    logic [N_FLOWS-1:0] valid_q;

    initial begin
        for (int i = 0; i < N_FLOWS; i++) begin
            flow_tag_ram[i] = 32'd0;
            exp_seq_ram[i]  = 32'd0;
        end
    end

    wire [IDX_W-1:0] flow_idx = src_ip_i[IDX_W-1:0] ^ dst_ip_i[IDX_W-1:0] ^
                                src_port_i[IDX_W-1:0] ^ dst_port_i[IDX_W-1:0];
    wire [31:0]      flow_tag = {src_ip_i[15:0], dst_port_i};
    wire             track_en = pkt_valid_i && (is_roce_i || is_tcp_i);

    wire [31:0] cur_tag = flow_tag_ram[flow_idx];
    wire [31:0] cur_exp = exp_seq_ram[flow_idx];
    wire        hit     = valid_q[flow_idx] && (cur_tag == flow_tag);
    wire        in_ord  = !hit || (pkt_seq_i == cur_exp);

    assign ooo_flag_o = track_en && !in_ord;

    // Reset-free LUTRAM write
    always_ff @(posedge clk) begin
        if (track_en && in_ord) begin
            flow_tag_ram[flow_idx] <= flow_tag;
            exp_seq_ram[flow_idx]  <= pkt_seq_i + seq_inc_i;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_q         <= '0;
            stat_in_order_o <= 64'd0;
            stat_ooo_o      <= 64'd0;
        end else if (track_en) begin
            if (in_ord) begin
                valid_q[flow_idx] <= 1'b1;
                stat_in_order_o   <= stat_in_order_o + 64'd1;
            end else begin
                stat_ooo_o        <= stat_ooo_o + 64'd1;
            end
        end
    end

endmodule
