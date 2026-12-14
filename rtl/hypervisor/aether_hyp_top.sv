// =============================================================================
// Subsystem D: Aether-Hyp FPGA Fabric Hypervisor Top (aether_hyp_top.sv)
//
// Teaching Note:
// Combines:
//   - N_SLOTS (default 4) vFPGA PR Decouplers with unforgeable `pd_id` stamping
//     and authenticated bitstream verification + BRAM zeroization
//   - Round-robin slot-to-firewall multiplexer
//   - Inline 1-cycle Hardware Capability & DMA Bounds Firewall
//   - Per-tenant Interrupt Virtualizer / Flood Limiter
//   - Automatic `IOTINVAL_PD` invalidation broadcast to Subsystem F (Aether-MMU)
// =============================================================================
module aether_hyp_top
    import aether_pkg::*;
#(
    parameter int N_SLOTS   = 4,
    parameter int N_TENANTS = 16
) (
    input  logic               clk,
    input  logic               rst_n,

    // Firewall tenant policy programming
    input  logic               fw_cfg_we_i,
    input  pd_id_t             fw_cfg_pd_id_i,
    input  logic               fw_cfg_active_i,
    input  cap_mask_t          fw_cfg_caps_i,
    input  logic [39:0]        fw_cfg_base_addr_i,
    input  logic [39:0]        fw_cfg_limit_addr_i,
    input  logic [15:0]        fw_cfg_quota_i,

    // Per-slot PR lifecycle control
    input  logic [N_SLOTS-1:0] slot_cmd_enable_i,
    input  logic [N_SLOTS-1:0] slot_cmd_reconfig_i,
    input  pd_id_t             slot_cmd_new_pd_i   [N_SLOTS],
    input  logic [63:0]        slot_cmd_exp_tag_i  [N_SLOTS],
    input  logic [N_SLOTS-1:0] slot_pr_done_i,
    input  logic [63:0]        slot_pr_auth_tag_i  [N_SLOTS],
    output logic [2:0]         slot_state_o        [N_SLOTS],
    output logic [N_SLOTS-1:0] slot_rst_n_o,
    output logic [N_SLOTS-1:0] slot_zeroize_o,

    // vFPGA Tenant Slot Memory/DMA Ports
    input  logic [N_SLOTS-1:0] slot_req_valid_i,
    output logic [N_SLOTS-1:0] slot_req_ready_o,
    input  mem_req_t           slot_req_i [N_SLOTS],

    // Authorized Downstream Memory Port (to Aether-MMU)
    output logic               mmu_req_valid_o,
    input  logic               mmu_req_ready_i,
    output mem_req_t           mmu_req_o,

    // Fault Response & Security Telemetry
    output logic               fault_resp_valid_o,
    output mem_resp_t          fault_resp_o,
    output logic [63:0]        stat_allowed_o,
    output logic [63:0]        stat_blocked_o,
    output logic [2:0]         last_fault_code_o,
    output pd_id_t             last_fault_pd_o,

    // TLB Invalidation Broadcast to Subsystem F on Tenant Teardown
    output logic               iotinval_pd_valid_o,
    output pd_id_t             iotinval_pd_id_o,

    // Virtualized Interrupts
    input  logic [7:0]         irq_min_period_i,
    input  logic [N_SLOTS-1:0] slot_irq_i,
    output logic [N_SLOTS-1:0] virt_irq_o,
    output logic [N_SLOTS-1:0] irq_throttled_o
);
    logic [N_SLOTS-1:0] dec_valid, dec_ready;
    mem_req_t           dec_req [N_SLOTS];
    logic [N_SLOTS-1:0] slot_inval_v;
    pd_id_t             slot_inval_pd [N_SLOTS];
    pd_id_t             slot_active_pd [N_SLOTS];

    genvar gs;
    generate
        for (gs = 0; gs < N_SLOTS; gs++) begin : gen_slot
            aether_pr_decoupler #(.ZEROIZE_CYCLES(4)) u_dec (
                .clk                 (clk),
                .rst_n               (rst_n),
                .cmd_enable_i        (slot_cmd_enable_i[gs]),
                .cmd_reconfig_i      (slot_cmd_reconfig_i[gs]),
                .cmd_new_pd_id_i     (slot_cmd_new_pd_i[gs]),
                .cmd_expected_tag_i  (slot_cmd_exp_tag_i[gs]),
                .pr_done_i           (slot_pr_done_i[gs]),
                .pr_auth_tag_i       (slot_pr_auth_tag_i[gs]),
                .inflight_cnt_i      (8'd0),
                .slot_req_valid_i    (slot_req_valid_i[gs]),
                .slot_req_ready_o    (slot_req_ready_o[gs]),
                .slot_req_i          (slot_req_i[gs]),
                .shell_req_valid_o   (dec_valid[gs]),
                .shell_req_ready_i   (dec_ready[gs]),
                .shell_req_o         (dec_req[gs]),
                .slot_rst_n_o        (slot_rst_n_o[gs]),
                .slot_zeroize_o      (slot_zeroize_o[gs]),
                .iotinval_pd_valid_o (slot_inval_v[gs]),
                .iotinval_pd_id_o    (slot_inval_pd[gs]),
                .active_pd_id_o      (slot_active_pd[gs]),
                .state_o             (slot_state_o[gs])
            );
        end
    endgenerate

    // Merge IOTINVAL pulses from any reconfiguring slot
    always_comb begin
        iotinval_pd_valid_o = 1'b0;
        iotinval_pd_id_o    = '0;
        for (int s = 0; s < N_SLOTS; s++) begin
            if (!iotinval_pd_valid_o && slot_inval_v[s]) begin
                iotinval_pd_valid_o = 1'b1;
                iotinval_pd_id_o    = slot_inval_pd[s];
            end
        end
    end

    // Round-robin select across decoupled slots into firewall
    logic [$clog2(N_SLOTS)-1:0] rr_idx_q, sel_idx;
    logic sel_valid;
    logic fw_in_ready;

    always_comb begin
        sel_valid = 1'b0;
        sel_idx   = '0;
        for (int k = 0; k < N_SLOTS; k++) begin
            int idx;
            idx = (int'(rr_idx_q) + k) % N_SLOTS;
            if (!sel_valid && dec_valid[idx]) begin
                sel_valid = 1'b1;
                sel_idx   = idx[$clog2(N_SLOTS)-1:0];
            end
        end
    end

    always_comb begin
        dec_ready = '0;
        if (sel_valid) begin
            dec_ready[sel_idx] = fw_in_ready;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) rr_idx_q <= '0;
        else if (sel_valid && fw_in_ready) rr_idx_q <= sel_idx + 1'b1;
    end

    logic        last_f_v;
    logic [39:0] last_f_addr;

    aether_hyp_firewall #(.N_TENANTS(N_TENANTS)) u_fw (
        .clk                (clk),
        .rst_n              (rst_n),
        .cfg_we_i           (fw_cfg_we_i),
        .cfg_pd_id_i        (fw_cfg_pd_id_i),
        .cfg_active_i       (fw_cfg_active_i),
        .cfg_caps_i         (fw_cfg_caps_i),
        .cfg_base_addr_i    (fw_cfg_base_addr_i),
        .cfg_limit_addr_i   (fw_cfg_limit_addr_i),
        .cfg_quota_i        (fw_cfg_quota_i),
        .s_req_valid_i      (sel_valid),
        .s_req_ready_o      (fw_in_ready),
        .s_req_i            (dec_req[sel_idx]),
        .m_req_valid_o      (mmu_req_valid_o),
        .m_req_ready_i      (mmu_req_ready_i),
        .m_req_o            (mmu_req_o),
        .fault_resp_valid_o (fault_resp_valid_o),
        .fault_resp_o       (fault_resp_o),
        .stat_allowed_o     (stat_allowed_o),
        .stat_blocked_o     (stat_blocked_o),
        .last_fault_valid_o (last_f_v),
        .last_fault_pd_o    (last_fault_pd_o),
        .last_fault_addr_o  (last_f_addr),
        .last_fault_code_o  (last_fault_code_o)
    );

    aether_irq_virt #(.N_SLOTS(N_SLOTS)) u_irq (
        .clk             (clk),
        .rst_n           (rst_n),
        .min_period_i    (irq_min_period_i),
        .slot_irq_i      (slot_irq_i),
        .virt_irq_o      (virt_irq_o),
        .irq_throttled_o (irq_throttled_o)
    );

endmodule
