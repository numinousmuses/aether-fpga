// =============================================================================
// Subsystem B: Programmable Match-Action Flow Classifier & ACL (aether_flow_classifier.sv)
//
// Teaching Note:
// Implements a runtime-programmable P4-style Match-Action table (N_RULES rules)
// plus default well-known AETHER fast-path steering:
//   - UDP 0xAE00 -> PKT_ACT_NET2SCHED  (Autonomous Hardware RPC / AI Inference)
//   - UDP 0xAE01 -> PKT_ACT_FIN_EXEC   (Ultra-low-latency Financial Market Data)
//   - UDP 0xAE02 -> PKT_ACT_STOR_QUERY (Computational Storage SQL Query)
//   - Malformed / bad IPv4 checksum / denied tenant ACL -> PKT_ACT_DROP
//
// All rules evaluate in parallel in 1 clock cycle (maps cleanly to Xilinx LUT6
// comparators) and compute a Toeplitz-like RSS hash for multi-queue steering.
// =============================================================================
module aether_flow_classifier
    import aether_pkg::*;
#(
    parameter int N_RULES = 16
) (
    input  logic        clk,
    input  logic        rst_n,

    // Control plane rule programming interface (Aether-RV64 / Hypervisor)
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

    // Streaming datapath (1-cycle registered)
    input  logic        s_valid,
    output logic        s_ready,
    input  logic [511:0] s_tdata,
    input  logic [63:0]  s_tkeep,
    input  logic        s_tlast,
    input  logic        s_sof,
    input  pkt_meta_t   s_meta,

    output logic        m_valid,
    input  logic        m_ready,
    output logic [511:0] m_tdata,
    output logic [63:0]  m_tkeep,
    output logic        m_tlast,
    output logic        m_sof,
    output pkt_meta_t   m_meta,
    output engine_type_e m_engine,
    output logic [2:0]  m_rss_queue
);
    typedef struct packed {
        logic         valid;
        logic [31:0]  dst_ip;
        logic [15:0]  dst_port;
        logic [11:0]  vlan_id;
        logic         match_ip;
        logic         match_port;
        logic         match_vlan;
        pd_id_t       pd_id;
        pkt_action_e  action;
        engine_type_e engine;
    } flow_rule_t;

    flow_rule_t rules_q [0:N_RULES-1];

    // Parallel rule evaluation
    logic        rule_hit;
    pkt_action_e hit_action;
    pd_id_t      hit_pd;
    engine_type_e hit_engine;

    always_comb begin
        rule_hit   = 1'b0;
        hit_action = PKT_ACT_HOST_DMA;
        hit_pd     = 4'd0;
        hit_engine = ENG_CPU;
        for (int i = 0; i < N_RULES; i++) begin
            logic m_ip, m_pt, m_vl;
            m_ip = !rules_q[i].match_ip   || (rules_q[i].dst_ip   == s_meta.dst_ip);
            m_pt = !rules_q[i].match_port || (rules_q[i].dst_port == s_meta.dst_port);
            m_vl = !rules_q[i].match_vlan || (rules_q[i].vlan_id  == s_meta.vlan_id);
            if (!rule_hit && rules_q[i].valid && m_ip && m_pt && m_vl) begin
                rule_hit   = 1'b1;
                hit_action = rules_q[i].action;
                hit_pd     = rules_q[i].pd_id;
                hit_engine = rules_q[i].engine;
            end
        end
    end

    // Lightweight XOR-fold RSS 3-bit queue hash (8 hardware queues)
    wire [31:0] rss_mix = s_meta.src_ip ^ s_meta.dst_ip ^ {s_meta.src_port, s_meta.dst_port};
    wire [2:0]  rss_q   = rss_mix[2:0] ^ rss_mix[10:8] ^ rss_mix[18:16] ^ rss_mix[26:24];

    // Registered pipeline stage
    logic         q_valid;
    logic [511:0] q_tdata;
    logic [63:0]  q_tkeep;
    logic         q_tlast;
    logic         q_sof;
    pkt_meta_t    q_meta;
    engine_type_e q_engine;
    logic [2:0]   q_rss;

    assign s_ready     = !q_valid || m_ready;
    assign m_valid     = q_valid;
    assign m_tdata     = q_tdata;
    assign m_tkeep     = q_tkeep;
    assign m_tlast     = q_tlast;
    assign m_sof       = q_sof;
    assign m_meta      = q_meta;
    assign m_engine    = q_engine;
    assign m_rss_queue = q_rss;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q_valid  <= 1'b0;
            q_tdata  <= '0;
            q_tkeep  <= '0;
            q_tlast  <= 1'b0;
            q_sof    <= 1'b0;
            q_meta   <= '0;
            q_engine <= ENG_CPU;
            q_rss    <= 3'd0;
            for (int i = 0; i < N_RULES; i++) rules_q[i] <= '0;
        end else begin
            if (cfg_we_i) begin
                rules_q[cfg_idx_i].valid      <= cfg_valid_i;
                rules_q[cfg_idx_i].dst_ip     <= cfg_dst_ip_i;
                rules_q[cfg_idx_i].dst_port   <= cfg_dst_port_i;
                rules_q[cfg_idx_i].vlan_id    <= cfg_vlan_i;
                rules_q[cfg_idx_i].match_ip   <= cfg_match_ip_i;
                rules_q[cfg_idx_i].match_port <= cfg_match_port_i;
                rules_q[cfg_idx_i].match_vlan <= cfg_match_vlan_i;
                rules_q[cfg_idx_i].pd_id      <= cfg_pd_id_i;
                rules_q[cfg_idx_i].action     <= cfg_action_i;
                rules_q[cfg_idx_i].engine     <= cfg_engine_i;
            end

            if (s_ready) begin
                q_valid <= s_valid;
                if (s_valid) begin
                    pkt_meta_t out_m;
                    engine_type_e out_e;
                    out_m = s_meta;
                    out_e = ENG_CPU;
                    if (s_meta.malformed || (s_meta.is_ipv4 && !s_meta.csum_ok)) begin
                        out_m.action = PKT_ACT_DROP;
                    end else if (rule_hit) begin
                        out_m.action = hit_action;
                        out_m.pd_id  = hit_pd;
                        out_e        = hit_engine;
                    end else if (s_meta.is_udp && (s_meta.dst_port == 16'hAE00)) begin
                        out_m.action = PKT_ACT_NET2SCHED;
                        out_m.pd_id  = s_meta.vlan_id[3:0];
                        out_e        = ENG_AI_VEC;
                    end else if (s_meta.is_udp && (s_meta.dst_port == 16'hAE01)) begin
                        out_m.action = PKT_ACT_FIN_EXEC;
                        out_m.pd_id  = s_meta.vlan_id[3:0];
                        out_e        = ENG_FIN;
                    end else if (s_meta.is_udp && (s_meta.dst_port == 16'hAE02)) begin
                        out_m.action = PKT_ACT_STOR_QUERY;
                        out_m.pd_id  = s_meta.vlan_id[3:0];
                        out_e        = ENG_STOR;
                    end else begin
                        out_m.action = PKT_ACT_HOST_DMA;
                        out_m.pd_id  = s_meta.vlan_id[3:0];
                        out_e        = ENG_CPU;
                    end
                    q_tdata  <= s_tdata;
                    q_tkeep  <= s_tkeep;
                    q_tlast  <= s_tlast;
                    q_sof    <= s_sof;
                    q_meta   <= out_m;
                    q_engine <= out_e;
                    q_rss    <= rss_q;
                end
            end
        end
    end

endmodule
