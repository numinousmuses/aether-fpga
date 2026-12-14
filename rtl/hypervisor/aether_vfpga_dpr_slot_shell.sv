// =============================================================================
// Subsystem D: Integrated vFPGA DPR Slot Shell (aether_vfpga_dpr_slot_shell.sv)
//
// Teaching Note:
// Binds the static shell's `aether_pr_decoupler` directly to the reconfigurable
// partition `aether_vfpga_slot_dpr` so that:
//   1. `inflight_cnt` from the live accelerator genuinely stalls `SLOT_DRAIN`
//      until every outstanding operation finishes.
//   2. `slot_zeroize` deterministically scrubs `secret_q` to 64'd0 before the
//      incoming tenant persona activates.
//   3. `IOTINVAL_PD` is pulsed to Subsystem F (Aether-MMU) with the old `pd_id`
//      at the exact moment draining completes.
//   4. `active_persona_q` only updates when bitstream authentication succeeds!
// =============================================================================
module aether_vfpga_dpr_slot_shell
    import aether_pkg::*;
#(
    parameter int ZEROIZE_CYCLES = 4
) (
    input  logic        clk,
    input  logic        rst_n,

    // Hypervisor Management Control
    input  logic        cmd_enable_i,
    input  logic        cmd_reconfig_i,
    input  pd_id_t      cmd_new_pd_id_i,
    input  logic [1:0]  cmd_new_persona_i,
    input  logic [63:0] cmd_expected_tag_i,

    // Physical PR / Versal PMC Bitstream Hook
    input  logic        pr_done_i,
    input  logic [63:0] pr_auth_tag_i,

    // Slot Memory Request Port (for spoofing / clamp verification)
    input  logic        slot_req_valid_i,
    output logic        slot_req_ready_o,
    input  mem_req_t    slot_req_i,

    output logic        shell_req_valid_o,
    input  logic        shell_req_ready_i,
    output mem_req_t    shell_req_o,

    // Tenant Private Secret State & Task Port
    input  logic        secret_wr_en_i,
    input  logic [63:0] secret_wdata_i,
    output logic [63:0] secret_rdata_o,

    input  logic        task_valid_i,
    output logic        task_ready_o,
    input  logic [63:0] task_arg_a_i,
    input  logic [63:0] task_arg_b_i,
    output logic        task_done_valid_o,
    output logic [63:0] task_done_result_o,
    output logic [1:0]  task_done_persona_o,

    // Observable Shell Status & MMU Invalidation Pulse
    output logic        iotinval_pd_valid_o,
    output pd_id_t      iotinval_pd_id_o,
    output pd_id_t      active_pd_id_o,
    output logic [1:0]  active_persona_o,
    output logic [2:0]  state_o
);
    logic       slot_rst_n;
    logic       slot_zeroize;
    logic [7:0] inflight_cnt;
    logic [1:0] active_persona_q, pending_persona_q;
    logic [2:0] dec_state;

    assign state_o          = dec_state;
    assign active_persona_o = active_persona_q;

    // Only commit the new persona when PR verification succeeds (SLOT_VERIFY -> SLOT_ACTIVE)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active_persona_q  <= 2'd0;
            pending_persona_q <= 2'd0;
        end else begin
            if (cmd_enable_i && dec_state == 3'd0) begin
                active_persona_q <= cmd_new_persona_i;
            end else if (cmd_reconfig_i && (dec_state == 3'd1 || dec_state == 3'd7)) begin
                pending_persona_q <= cmd_new_persona_i;
            end else if (dec_state == 3'd6 && pr_auth_tag_i == cmd_expected_tag_i) begin
                active_persona_q <= pending_persona_q;
            end
        end
    end

    aether_pr_decoupler #(.ZEROIZE_CYCLES(ZEROIZE_CYCLES)) u_decoupler (
        .clk                 (clk),
        .rst_n               (rst_n),
        .cmd_enable_i        (cmd_enable_i),
        .cmd_reconfig_i      (cmd_reconfig_i),
        .cmd_new_pd_id_i     (cmd_new_pd_id_i),
        .cmd_expected_tag_i  (cmd_expected_tag_i),
        .pr_done_i           (pr_done_i),
        .pr_auth_tag_i       (pr_auth_tag_i),
        .inflight_cnt_i      (inflight_cnt),
        .slot_req_valid_i    (slot_req_valid_i),
        .slot_req_ready_o    (slot_req_ready_o),
        .slot_req_i          (slot_req_i),
        .shell_req_valid_o   (shell_req_valid_o),
        .shell_req_ready_i   (shell_req_ready_i),
        .shell_req_o         (shell_req_o),
        .slot_rst_n_o        (slot_rst_n),
        .slot_zeroize_o      (slot_zeroize),
        .iotinval_pd_valid_o (iotinval_pd_valid_o),
        .iotinval_pd_id_o    (iotinval_pd_id_o),
        .active_pd_id_o      (active_pd_id_o),
        .state_o             (dec_state)
    );

    aether_vfpga_slot_dpr u_slot (
        .clk                 (clk),
        .rst_n               (rst_n),
        .slot_rst_n_i        (slot_rst_n),
        .slot_zeroize_i      (slot_zeroize),
        .active_persona_i    (active_persona_q),
        .inflight_cnt_o      (inflight_cnt),
        .secret_wr_en_i      (secret_wr_en_i),
        .secret_wdata_i      (secret_wdata_i),
        .secret_rdata_o      (secret_rdata_o),
        .task_valid_i        (task_valid_i),
        .task_ready_o        (task_ready_o),
        .task_arg_a_i        (task_arg_a_i),
        .task_arg_b_i        (task_arg_b_i),
        .task_done_valid_o   (task_done_valid_o),
        .task_done_result_o  (task_done_result_o),
        .task_done_persona_o (task_done_persona_o)
    );

endmodule
