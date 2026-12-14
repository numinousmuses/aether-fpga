// =============================================================================
// Subsystem B: Aether-NIC Programmable 512-bit SmartNIC Top (aether_nic_top.sv)
//
// Teaching Note:
// Integrates the complete 512-bit cut-through RX pipeline + autonomous TX reply
// builder into a single independently verifiable & synthesizable SmartNIC:
//   RX Path (5 cycles total, zero bubbles -> 200G @ 390.625 MHz):
//     Ingress 512b -> Parser (1 cyc) -> Flow Classifier/ACL (1 cyc) ->
//     QoS/Dispatch Router ->
//       (a) Direct Net2Sched -> Subsystem C (`task_valid_o`)
//       (b) Host/Memory DMA Stream (`dma_rx_*`)
//       (c) Autonomous Egress Forwarding (`tx_*`)
//   TX Reply Path:
//     Accepts autonomous hardware completion notifications (`tx_reply_valid_i`)
//     from Accelerators/Storage/Scheduler and constructs valid Ethernet+IPv4+UDP
//     reply frames directly in hardware with ZERO host CPU involvement!
// =============================================================================
module aether_nic_top
    import aether_pkg::*;
#(
    parameter int N_RULES = 16
) (
    input  logic        clk,
    input  logic        rst_n,

    // Control plane flow-rule configuration
    input  logic        cfg_we_i,
    input  logic [$clog2(N_RULES)-1:0] cfg_idx_i,
    input  logic        cfg_valid_i,
    input  logic [31:0] cfg_dst_ip_i,
    input  logic [15:0] cfg_dst_port_i,
    input  logic [11:0] cfg_vlan_i,
    input  logic        cfg_match_ip_i,
    input  logic        cfg_match_port_i,
    input  logic        cfg_match_vlan_i,
    input  pd_id_t      cfg_pd_id_i,
    input  pkt_action_e cfg_action_i,
    input  engine_type_e cfg_engine_i,

    // Per-queue QoS shaper configuration (0 = unlimited)
    input  logic [7:0][15:0] qos_rate_inc_i,
    input  logic [7:0][15:0] qos_burst_max_i,

    // Physical MAC RX (512-bit AXI4-Stream)
    input  logic        mac_rx_valid,
    output logic        mac_rx_ready,
    input  logic [511:0] mac_rx_tdata,
    input  logic [63:0]  mac_rx_tkeep,
    input  logic        mac_rx_tlast,

    // Physical MAC TX (512-bit AXI4-Stream)
    output logic        mac_tx_valid,
    input  logic        mac_tx_ready,
    output logic [511:0] mac_tx_tdata,
    output logic [63:0]  mac_tx_tkeep,
    output logic        mac_tx_tlast,

    // Direct Network-to-Scheduler Output (Subsystem C)
    output logic        sched_task_valid_o,
    input  logic        sched_task_ready_i,
    output task_desc_t  sched_task_desc_o,

    // Host / Memory DMA RX Output (for non-offloaded frames)
    output logic        dma_rx_valid_o,
    input  logic        dma_rx_ready_i,
    output logic [511:0] dma_rx_tdata_o,
    output logic [63:0]  dma_rx_tkeep_o,
    output logic        dma_rx_tlast_o,
    output pkt_meta_t   dma_rx_meta_o,

    // Autonomous Hardware Reply Input (from Scheduler / Accelerators / Storage)
    input  logic        tx_reply_valid_i,
    output logic        tx_reply_ready_o,
    input  logic [31:0] tx_reply_dst_ip_i,
    input  logic [15:0] tx_reply_dst_port_i,
    input  logic [63:0] tx_reply_payload_i,
    input  pd_id_t      tx_reply_pd_id_i,

    // Hardware Telemetry Counters
    output logic [63:0] stat_rx_pkts_o,
    output logic [63:0] stat_rx_beats_o,
    output logic [63:0] stat_drop_pkts_o,
    output logic [63:0] stat_sched_launches_o,
    output logic [63:0] stat_tx_pkts_o,
    output logic [63:0] stat_transport_in_order_o,
    output logic [63:0] stat_transport_ooo_o,
    output logic [63:0] ptp_time_o
);
    // Stage 1: Cut-through L2/L3/L4 Parser
    logic        p_valid, p_ready, p_tlast, p_sof;
    logic [511:0] p_tdata;
    logic [63:0]  p_tkeep;
    pkt_meta_t   p_meta;

    aether_pkt_parser u_parser (
        .clk     (clk),
        .rst_n   (rst_n),
        .s_valid (mac_rx_valid),
        .s_ready (mac_rx_ready),
        .s_tdata (mac_rx_tdata),
        .s_tkeep (mac_rx_tkeep),
        .s_tlast (mac_rx_tlast),
        .m_valid (p_valid),
        .m_ready (p_ready),
        .m_tdata (p_tdata),
        .m_tkeep (p_tkeep),
        .m_tlast (p_tlast),
        .m_sof   (p_sof),
        .m_meta  (p_meta)
    );

    // Stage 2: Programmable Match-Action Classifier + RSS
    logic        c_valid, c_ready, c_tlast, c_sof;
    logic [511:0] c_tdata;
    logic [63:0]  c_tkeep;
    pkt_meta_t   c_meta;
    engine_type_e c_engine;
    logic [2:0]  c_rss_q;

    aether_flow_classifier #(.N_RULES(N_RULES)) u_classifier (
        .clk              (clk),
        .rst_n            (rst_n),
        .cfg_we_i         (cfg_we_i),
        .cfg_idx_i        (cfg_idx_i),
        .cfg_valid_i      (cfg_valid_i),
        .cfg_dst_ip_i     (cfg_dst_ip_i),
        .cfg_dst_port_i   (cfg_dst_port_i),
        .cfg_vlan_i       (cfg_vlan_i),
        .cfg_match_ip_i   (cfg_match_ip_i),
        .cfg_match_port_i (cfg_match_port_i),
        .cfg_match_vlan_i (cfg_match_vlan_i),
        .cfg_pd_id_i      (cfg_pd_id_i),
        .cfg_action_i     (cfg_action_i),
        .cfg_engine_i     (cfg_engine_i),
        .s_valid          (p_valid),
        .s_ready          (p_ready),
        .s_tdata          (p_tdata),
        .s_tkeep          (p_tkeep),
        .s_tlast          (p_tlast),
        .s_sof            (p_sof),
        .s_meta           (p_meta),
        .m_valid          (c_valid),
        .m_ready          (c_ready),
        .m_tdata          (c_tdata),
        .m_tkeep          (c_tkeep),
        .m_tlast          (c_tlast),
        .m_sof            (c_sof),
        .m_meta           (c_meta),
        .m_engine         (c_engine),
        .m_rss_queue      (c_rss_q)
    );

    // Stage 3: Per-Tenant Token-Bucket QoS Shaper & Hardware PTP Timer
    logic qos_allow;
    aether_qos_shaper u_qos (
        .clk         (clk),
        .rst_n       (rst_n),
        .rate_inc_i  (qos_rate_inc_i),
        .burst_max_i (qos_burst_max_i),
        .chk_valid_i (c_valid && c_ready && (c_meta.action != PKT_ACT_DROP)),
        .chk_queue_i (c_rss_q),
        .chk_bytes_i (8'd64),
        .chk_allow_o (qos_allow),
        .ptp_time_o  (ptp_time_o)
    );

    // Direct Network-to-Scheduler Fast Path
    logic n2s_ready;
    aether_net2sched u_net2sched (
        .clk          (clk),
        .rst_n        (rst_n),
        .s_valid      (c_valid && qos_allow),
        .s_ready      (n2s_ready),
        .s_tdata      (c_tdata),
        .s_sof        (c_sof),
        .s_meta       (c_meta),
        .s_engine     (c_engine),
        .task_valid_o (sched_task_valid_o),
        .task_ready_i (sched_task_ready_i),
        .task_desc_o  (sched_task_desc_o)
    );

    // Action routing & backpressure
    wire act_drop  = (c_meta.action == PKT_ACT_DROP) || !qos_allow;
    wire act_sched = (c_meta.action == PKT_ACT_NET2SCHED) ||
                     (c_meta.action == PKT_ACT_FIN_EXEC)  ||
                     (c_meta.action == PKT_ACT_STOR_QUERY);
    wire act_dma   = (c_meta.action == PKT_ACT_HOST_DMA);
    wire act_fwd   = (c_meta.action == PKT_ACT_FORWARD);

    assign dma_rx_valid_o = c_valid && qos_allow && act_dma;
    assign dma_rx_tdata_o = c_tdata;
    assign dma_rx_tkeep_o = c_tkeep;
    assign dma_rx_tlast_o = c_tlast;
    assign dma_rx_meta_o  = c_meta;

    // Stage 3b: Hardware RoCEv2 BTH PSN / TCP SEQ Connection Sequence Tracker
    // RoCEv2 BTH (12B) starts right after IPv4+UDP (byte 42): PSN is low 24b at bytes 50..53
    // TCP SEQ (32b) starts at IPv4+4 (byte 38..41)
    wire [31:0] roce_psn = {8'd0, c_tdata[51*8 +: 8], c_tdata[52*8 +: 8], c_tdata[53*8 +: 8]};
    wire [31:0] tcp_seq  = {c_tdata[38*8 +: 8], c_tdata[39*8 +: 8], c_tdata[40*8 +: 8], c_tdata[41*8 +: 8]};
    logic       transport_ooo;

    aether_transport_track #(.N_FLOWS(16)) u_transport_track (
        .clk             (clk),
        .rst_n           (rst_n),
        .pkt_valid_i     (c_valid && c_ready && c_sof && !act_drop && c_meta.is_ipv4),
        .is_roce_i       (c_meta.is_roce),
        .is_tcp_i        (c_meta.is_tcp),
        .src_ip_i        (c_meta.src_ip),
        .dst_ip_i        (c_meta.dst_ip),
        .src_port_i      (c_meta.src_port),
        .dst_port_i      (c_meta.dst_port),
        .pkt_seq_i       (c_meta.is_roce ? roce_psn : tcp_seq),
        .seq_inc_i       (32'd1),
        .ooo_flag_o      (transport_ooo),
        .stat_in_order_o (stat_transport_in_order_o),
        .stat_ooo_o      (stat_transport_ooo_o)
    );

    // Hardware RFC 1071 IPv4 Header Checksum Generator for Autonomous TX Replies
    function automatic logic [15:0] calc_reply_ipv4_csum(input logic [31:0] dst_ip);
        logic [19:0] acc;
        logic [16:0] f1;
        logic [15:0] f2;
        // 16-bit big-endian words of our 20B IPv4 reply header:
        //   w0=0x4500, w1=0x0032(len=50), w2=0x0000(id), w3=0x4000(DF),
        //   w4=0x4011(ttl=64,proto=UDP), w5=0x0000(csum),
        //   w6=0x0A00, w7=0x0001 (src=10.0.0.1), w8=dst_ip[31:16], w9=dst_ip[15:0]
        acc = 20'h04500 + 20'h00032 + 20'h04000 + 20'h04011 + 20'h00A00 + 20'h00001
            + {4'd0, dst_ip[31:16]} + {4'd0, dst_ip[15:0]};
        f1  = {1'b0, acc[15:0]} + {13'd0, acc[19:16]};
        f2  = f1[15:0] + {15'd0, f1[16]};
        return ~f2;
    endfunction

    // Autonomous TX Arbiter: prioritizes hardware reply packets, else cut-through forward
    logic [511:0] reply_frame;
    always_comb begin
        logic [15:0] tx_ip_csum;
        tx_ip_csum  = calc_reply_ipv4_csum(tx_reply_dst_ip_i);
        reply_frame = 512'd0;
        // Build RFC-compliant 64-byte Ethernet + IPv4 + UDP reply frame in hardware!
        // Dst MAC = AA:BB:CC:DD:EE:FF, Src MAC = 02:AE:7E:00:00:01, EtherType = 0x0800
        reply_frame[0*8  +: 48] = 48'hFF_EE_DD_CC_BB_AA;
        reply_frame[6*8  +: 48] = 48'h01_00_00_7E_AE_02;
        reply_frame[12*8 +: 16] = 16'h00_08; // 0x0800 big-endian
        // IPv4 header: ver=4, ihl=5, len=50, DF, ttl=64, proto=17(UDP), valid RFC 1071 csum
        reply_frame[14*8 +: 8]  = 8'h45;
        reply_frame[16*8 +: 16] = 16'h32_00; // 50 bytes
        reply_frame[20*8 +: 16] = 16'h00_40; // DF flag (0x4000 BE)
        reply_frame[22*8 +: 8]  = 8'd64;     // TTL = 64
        reply_frame[23*8 +: 8]  = 8'd17;     // UDP
        reply_frame[24*8 +: 16] = {tx_ip_csum[7:0], tx_ip_csum[15:8]};
        reply_frame[26*8 +: 32] = 32'h01_00_00_0A; // Src IP 10.0.0.1
        reply_frame[30*8 +: 32] = {tx_reply_dst_ip_i[7:0], tx_reply_dst_ip_i[15:8],
                                   tx_reply_dst_ip_i[23:16], tx_reply_dst_ip_i[31:24]};
        // UDP header: SrcPort=0xAE00, DstPort=tx_reply_dst_port_i, Len=30
        reply_frame[34*8 +: 16] = 16'h00_AE;
        reply_frame[36*8 +: 16] = {tx_reply_dst_port_i[7:0], tx_reply_dst_port_i[15:8]};
        reply_frame[38*8 +: 16] = 16'h1E_00;
        // Payload: 64-bit result + 64-bit hardware PTP timestamp + pd_id
        reply_frame[42*8 +: 64] = tx_reply_payload_i;
        reply_frame[50*8 +: 64] = ptp_time_o;
        reply_frame[58*8 +: 8]  = {4'd0, tx_reply_pd_id_i};
    end

    wire use_reply_tx   = tx_reply_valid_i;
    assign tx_reply_ready_o = mac_tx_ready;

    assign mac_tx_valid = use_reply_tx ? 1'b1        : (c_valid && qos_allow && act_fwd);
    assign mac_tx_tdata = use_reply_tx ? reply_frame : c_tdata;
    assign mac_tx_tkeep = use_reply_tx ? 64'hFFFF_FFFF_FFFF_FFFF : c_tkeep;
    assign mac_tx_tlast = use_reply_tx ? 1'b1        : c_tlast;

    assign c_ready = act_drop  ? 1'b1 :
                     act_sched ? n2s_ready :
                     act_dma   ? dma_rx_ready_i :
                     act_fwd   ? (!use_reply_tx && mac_tx_ready) : 1'b1;

    // Telemetry counters
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stat_rx_pkts_o        <= 64'd0;
            stat_rx_beats_o       <= 64'd0;
            stat_drop_pkts_o      <= 64'd0;
            stat_sched_launches_o <= 64'd0;
            stat_tx_pkts_o        <= 64'd0;
        end else begin
            if (mac_rx_valid && mac_rx_ready) begin
                stat_rx_beats_o <= stat_rx_beats_o + 64'd1;
                if (mac_rx_tlast) stat_rx_pkts_o <= stat_rx_pkts_o + 64'd1;
            end
            if (c_valid && c_ready && c_sof && act_drop) begin
                stat_drop_pkts_o <= stat_drop_pkts_o + 64'd1;
            end
            if (sched_task_valid_o && sched_task_ready_i) begin
                stat_sched_launches_o <= stat_sched_launches_o + 64'd1;
            end
            if (mac_tx_valid && mac_tx_ready && mac_tx_tlast) begin
                stat_tx_pkts_o <= stat_tx_pkts_o + 64'd1;
            end
        end
    end

endmodule
