// =============================================================================
// Subsystem F: Aether-MMU Unified Hardware Memory Manager Top (aether_mmu_top.sv)
//
// Teaching Note:
// Unifies shared virtual memory for CPU cores, SmartNIC DMA, Computational
// Storage DMA, and vFPGA accelerators:
//   - N_LANES (default 4) parallel L1 TLBs -> 1 translation/cycle/lane
//     (4 translations/cycle = 1.6 billion translations/s @ 400 MHz!)
//   - Autonomous 3-level Sv39 Hardware Page Table Walker (PTW) refilling any
//     missing lane without host CPU traps
//   - Per-tenant `satp_root_ppn_q[pd_id]` configuration table
//   - Broadcast `SFENCE.VMA` / `IOTINVAL_PD` invalidation across all L1 TLBs
//   - QoS-weighted backing HBM2e/DDR memory arbiter + telemetry counters
// =============================================================================
module aether_mmu_top
    import aether_pkg::*;
#(
    parameter int N_LANES     = 4,
    parameter int TLB_ENTRIES = 16
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Per-tenant Sv39 root page table pointer programming (Hypervisor/OS)
    input  logic                    pt_cfg_we_i,
    input  pd_id_t                  pt_cfg_pd_id_i,
    input  logic [27:0]             pt_cfg_root_ppn_i,

    // Per-lane HBM/DDR QoS weights
    input  logic [N_LANES-1:0][3:0] lane_weights_i,

    // Translation Invalidation Broadcast (from CPU SFENCE.VMA or Hyp IOTINVAL_PD)
    input  logic                    inval_valid_i,
    input  logic [1:0]              inval_mode_i,
    input  pd_id_t                  inval_pd_id_i,
    input  asid_t                   inval_asid_i,
    input  logic [26:0]             inval_vpn_i,

    // N_LANES Virtual/Physical Translation Request Ports
    input  logic [N_LANES-1:0]      lane_req_valid_i,
    output logic [N_LANES-1:0]      lane_req_ready_o,
    input  mem_req_t                lane_req_i [N_LANES],

    // Translated Output per Lane (1-cycle hit latency!)
    output logic [N_LANES-1:0]      lane_tr_valid_o,
    output logic [N_LANES-1:0]      lane_tr_fault_o,
    output logic [39:0]             lane_tr_pa_o [N_LANES],

    // Physical Memory Read Port for Hardware Page Table Walker
    output logic                    ptw_mem_req_valid_o,
    input  logic                    ptw_mem_req_ready_i,
    output logic [39:0]             ptw_mem_req_addr_o,
    input  logic                    ptw_mem_resp_valid_i,
    input  logic [63:0]             ptw_mem_resp_data_i,

    // Arbitrated Translated Physical Memory Output to Backing HBM/DDR
    output logic                    phys_mem_valid_o,
    input  logic                    phys_mem_ready_i,
    output mem_req_t                phys_mem_req_o,

    // Telemetry
    output logic [63:0]             stat_tlb_hits_o,
    output logic [63:0]             stat_tlb_misses_o,
    output logic [63:0]             stat_ptw_walks_o,
    output logic [63:0]             stat_page_faults_o
);
    logic [27:0] root_ppn_q [0:15];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < 16; i++) root_ppn_q[i] <= 28'd0;
        end else if (pt_cfg_we_i) begin
            root_ppn_q[pt_cfg_pd_id_i] <= pt_cfg_root_ppn_i;
        end
    end

    // Parallel L1 TLBs (1 per lane -> up to N_LANES hits/cycle!)
    logic [N_LANES-1:0] tlb_hit, tlb_perm_ok;
    logic [39:0]        tlb_pa [N_LANES];

    // PTW signals
    logic        ptw_req_valid, ptw_req_ready;
    logic        ptw_done_valid, ptw_fault;
    pd_id_t      ptw_done_pd;
    asid_t       ptw_done_asid;
    logic [26:0] ptw_done_vpn;
    logic [1:0]  ptw_done_lvl;
    logic [27:0] ptw_done_ppn;
    logic        ptw_done_r, ptw_done_w, ptw_done_x, ptw_done_g;

    // Track which lane owns the active PTW walk
    logic [$clog2(N_LANES)-1:0] ptw_owner_q;
    logic                       ptw_busy_q;

    genvar gl;
    generate
        for (gl = 0; gl < N_LANES; gl++) begin : gen_tlb
            wire fill_this = ptw_done_valid && !ptw_fault; // Broadcast refill to all L1s for shared SVM!
            aether_tlb #(.N_ENTRIES(TLB_ENTRIES)) u_tlb (
                .clk           (clk),
                .rst_n         (rst_n),
                .req_valid_i   (lane_req_valid_i[gl] && lane_req_i[gl].use_va),
                .req_pd_id_i   (lane_req_i[gl].pd_id),
                .req_asid_i    (lane_req_i[gl].asid),
                .req_op_i      (lane_req_i[gl].op),
                .req_va_i      (lane_req_i[gl].addr[38:0]),
                .hit_o         (tlb_hit[gl]),
                .perm_ok_o     (tlb_perm_ok[gl]),
                .pa_o          (tlb_pa[gl]),
                .fill_valid_i  (fill_this),
                .fill_pd_id_i  (ptw_done_pd),
                .fill_asid_i   (ptw_done_asid),
                .fill_vpn_i    (ptw_done_vpn),
                .fill_pg_lvl_i (ptw_done_lvl),
                .fill_ppn_i    (ptw_done_ppn),
                .fill_r_i      (ptw_done_r),
                .fill_w_i      (ptw_done_w),
                .fill_x_i      (ptw_done_x),
                .fill_g_i      (ptw_done_g),
                .inval_valid_i (inval_valid_i),
                .inval_mode_i  (inval_mode_i),
                .inval_pd_id_i (inval_pd_id_i),
                .inval_asid_i  (inval_asid_i),
                .inval_vpn_i   (inval_vpn_i)
            );
        end
    endgenerate

    // Detect first missing lane to feed PTW
    logic                       miss_any;
    logic [$clog2(N_LANES)-1:0] miss_lane;
    logic [N_LANES-1:0]         lane_miss_vec;

    always_comb begin
        miss_any  = 1'b0;
        miss_lane = '0;
        for (int l = 0; l < N_LANES; l++) begin
            lane_miss_vec[l] = lane_req_valid_i[l] && lane_req_i[l].use_va && !tlb_hit[l];
            if (!miss_any && lane_miss_vec[l]) begin
                miss_any  = 1'b1;
                miss_lane = l[$clog2(N_LANES)-1:0];
            end
        end
    end

    assign ptw_req_valid = miss_any && !ptw_busy_q;

    aether_ptw u_ptw (
        .clk                 (clk),
        .rst_n               (rst_n),
        .walk_req_valid_i    (ptw_req_valid),
        .walk_req_ready_o    (ptw_req_ready),
        .walk_pd_id_i        (lane_req_i[miss_lane].pd_id),
        .walk_asid_i         (lane_req_i[miss_lane].asid),
        .walk_root_ppn_i     (root_ppn_q[lane_req_i[miss_lane].pd_id]),
        .walk_va_i           (lane_req_i[miss_lane].addr[38:0]),
        .pt_mem_req_valid_o  (ptw_mem_req_valid_o),
        .pt_mem_req_ready_i  (ptw_mem_req_ready_i),
        .pt_mem_req_addr_o   (ptw_mem_req_addr_o),
        .pt_mem_resp_valid_i (ptw_mem_resp_valid_i),
        .pt_mem_resp_data_i  (ptw_mem_resp_data_i),
        .walk_done_valid_o   (ptw_done_valid),
        .walk_fault_o        (ptw_fault),
        .walk_done_pd_id_o   (ptw_done_pd),
        .walk_done_asid_o    (ptw_done_asid),
        .walk_done_vpn_o     (ptw_done_vpn),
        .walk_done_pg_lvl_o  (ptw_done_lvl),
        .walk_done_ppn_o     (ptw_done_ppn),
        .walk_done_r_o       (ptw_done_r),
        .walk_done_w_o       (ptw_done_w),
        .walk_done_x_o       (ptw_done_x),
        .walk_done_g_o       (ptw_done_g)
    );

    // Build translated physical memory requests for QoS Arbiter
    logic [N_LANES-1:0] qos_in_valid, qos_in_ready;
    mem_req_t           qos_in_req [N_LANES];

    always_comb begin
        for (int l = 0; l < N_LANES; l++) begin
            logic bypass_phys;
            logic hit_ok;
            logic perm_fault;
            logic walk_fault_here;

            bypass_phys     = lane_req_valid_i[l] && !lane_req_i[l].use_va;
            hit_ok          = lane_req_valid_i[l] && lane_req_i[l].use_va && tlb_hit[l] && tlb_perm_ok[l];
            perm_fault      = lane_req_valid_i[l] && lane_req_i[l].use_va && tlb_hit[l] && !tlb_perm_ok[l];
            walk_fault_here = ptw_done_valid && ptw_fault && (ptw_owner_q == l[$clog2(N_LANES)-1:0]);

            lane_tr_valid_o[l] = bypass_phys || hit_ok;
            lane_tr_fault_o[l] = perm_fault  || walk_fault_here;
            lane_tr_pa_o[l]    = bypass_phys ? lane_req_i[l].addr : tlb_pa[l];

            qos_in_valid[l]      = lane_tr_valid_o[l];
            qos_in_req[l]        = lane_req_i[l];
            qos_in_req[l].addr   = lane_tr_pa_o[l];
            qos_in_req[l].use_va = 1'b0;
        end
    end

    always_comb begin
        for (int l = 0; l < N_LANES; l++) begin
            lane_req_ready_o[l] = lane_tr_valid_o[l] ? qos_in_ready[l] : lane_tr_fault_o[l];
        end
    end

    aether_mem_qos #(.N_LANES(N_LANES)) u_qos (
        .clk            (clk),
        .rst_n          (rst_n),
        .lane_weights_i (lane_weights_i),
        .in_valid_i     (qos_in_valid),
        .in_ready_o     (qos_in_ready),
        .in_req_i       (qos_in_req),
        .mem_valid_o    (phys_mem_valid_o),
        .mem_ready_i    (phys_mem_ready_i),
        .mem_req_o      (phys_mem_req_o)
    );

    // PTW state & telemetry counters
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ptw_busy_q         <= 1'b0;
            ptw_owner_q        <= '0;
            stat_tlb_hits_o    <= 64'd0;
            stat_tlb_misses_o  <= 64'd0;
            stat_ptw_walks_o   <= 64'd0;
            stat_page_faults_o <= 64'd0;
        end else begin
            logic [2:0] hits_c, faults_c;
            hits_c   = 3'd0;
            faults_c = 3'd0;
            for (int l = 0; l < N_LANES; l++) begin
                if (lane_req_valid_i[l] && lane_req_i[l].use_va && tlb_hit[l] && lane_req_ready_o[l])
                    hits_c = hits_c + 3'd1;
                if (lane_tr_fault_o[l])
                    faults_c = faults_c + 3'd1;
            end
            stat_tlb_hits_o    <= stat_tlb_hits_o + {61'd0, hits_c};
            stat_page_faults_o <= stat_page_faults_o + {61'd0, faults_c};

            if (ptw_req_valid && ptw_req_ready) begin
                ptw_busy_q        <= 1'b1;
                ptw_owner_q       <= miss_lane;
                stat_tlb_misses_o <= stat_tlb_misses_o + 64'd1;
                stat_ptw_walks_o  <= stat_ptw_walks_o + 64'd1;
            end else if (ptw_done_valid) begin
                ptw_busy_q <= 1'b0;
            end
        end
    end

endmodule
