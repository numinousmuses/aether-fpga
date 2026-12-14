// =============================================================================
// Subsystem D: vFPGA Partial Reconfiguration Decoupler & Zeroizer (aether_pr_decoupler.sv)
//
// Teaching Note:
// During Dynamic Partial Reconfiguration (DPR) of an FPGA region, internal
// routing toggles randomly ("glitches"). Without a hardware decoupler, those
// glitches corrupt the static shell's AXI/MMU/SmartNIC buses!
// Furthermore, simply loading Tenant B over Tenant A without scrubbing local
// BRAM/FF state leaks Tenant A's secrets!
//
// Lifecycle FSM:
//   SLOT_IDLE -> SLOT_ACTIVE (normal execution)
//   Teardown/Reconfig command:
//     SLOT_ISOLATE (clamp outputs=0 immediately)
//     -> SLOT_DRAIN (wait for in-flight transactions == 0)
//     -> SLOT_ZEROIZE (assert slot_zeroize_o for ZEROIZE_CYCLES + emit IOTINVAL_PD!)
//     -> SLOT_RECONFIG (wait for bitstream PR done)
//     -> SLOT_VERIFY (check 64-bit bitstream auth tag == expected_tag)
//     -> SLOT_ACTIVE (or SLOT_FAULT if auth fails!)
// =============================================================================
module aether_pr_decoupler
    import aether_pkg::*;
#(
    parameter int ZEROIZE_CYCLES = 8
) (
    input  logic        clk,
    input  logic        rst_n,

    // Hypervisor Management Commands
    input  logic        cmd_enable_i,      // Enable initial or verified slot
    input  logic        cmd_reconfig_i,    // Trigger safe teardown + PR sequence
    input  pd_id_t      cmd_new_pd_id_i,
    input  logic [63:0] cmd_expected_tag_i,

    // Physical PR / ICAP / Versal PMC Status Hook
    input  logic        pr_done_i,
    input  logic [63:0] pr_auth_tag_i,
    input  logic [7:0]  inflight_cnt_i,

    // Slot Boundary Signals (clamped whenever state != SLOT_ACTIVE)
    input  logic        slot_req_valid_i,
    output logic        slot_req_ready_o,
    input  mem_req_t    slot_req_i,

    output logic        shell_req_valid_o,
    input  logic        shell_req_ready_i,
    output mem_req_t    shell_req_o,

    // Control Outputs to Slot & Subsystem F (MMU)
    output logic        slot_rst_n_o,
    output logic        slot_zeroize_o,
    output logic        iotinval_pd_valid_o,
    output pd_id_t      iotinval_pd_id_o,
    output pd_id_t      active_pd_id_o,
    output logic [2:0]  state_o
);
    typedef enum logic [2:0] {
        SLOT_IDLE     = 3'd0,
        SLOT_ACTIVE   = 3'd1,
        SLOT_ISOLATE  = 3'd2,
        SLOT_DRAIN    = 3'd3,
        SLOT_ZEROIZE  = 3'd4,
        SLOT_RECONFIG = 3'd5,
        SLOT_VERIFY   = 3'd6,
        SLOT_FAULT    = 3'd7
    } slot_state_e;

    slot_state_e state_q;
    pd_id_t      pd_id_q, next_pd_q;
    logic [63:0] exp_tag_q;
    logic [7:0]  zero_cnt_q;

    assign state_o        = state_q;
    assign active_pd_id_o = pd_id_q;
    // Keep slot out of reset during SLOT_ISOLATE & SLOT_DRAIN so in-flight ops finish cleanly;
    // hold slot in reset during IDLE, ZEROIZE, RECONFIG, VERIFY, and FAULT quarantine!
    assign slot_rst_n_o   = rst_n && (state_q == SLOT_ACTIVE || state_q == SLOT_ISOLATE || state_q == SLOT_DRAIN);
    assign slot_zeroize_o = (state_q == SLOT_ZEROIZE);

    // Hardware Boundary Clamp & Unforgeable pd_id Stamping!
    // Even if tenant logic tries to spoof `slot_req_i.pd_id`, the static shell
    // overwrites `shell_req_o.pd_id` with the hypervisor-owned `pd_id_q`!
    assign shell_req_valid_o = (state_q == SLOT_ACTIVE) ? slot_req_valid_i : 1'b0;
    assign slot_req_ready_o  = (state_q == SLOT_ACTIVE) ? shell_req_ready_i : 1'b0;

    always_comb begin
        shell_req_o       = slot_req_i;
        shell_req_o.pd_id = pd_id_q; // UNFORGEABLE hardware-stamped pd_id!
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q             <= SLOT_IDLE;
            pd_id_q             <= '0;
            next_pd_q           <= '0;
            exp_tag_q           <= 64'd0;
            zero_cnt_q          <= 8'd0;
            iotinval_pd_valid_o <= 1'b0;
            iotinval_pd_id_o    <= '0;
        end else begin
            iotinval_pd_valid_o <= 1'b0;

            unique case (state_q)
                SLOT_IDLE: begin
                    if (cmd_enable_i) begin
                        pd_id_q <= cmd_new_pd_id_i;
                        state_q <= SLOT_ACTIVE;
                    end
                end

                SLOT_ACTIVE: begin
                    if (cmd_reconfig_i) begin
                        next_pd_q <= cmd_new_pd_id_i;
                        exp_tag_q <= cmd_expected_tag_i;
                        state_q   <= SLOT_ISOLATE;
                    end
                end

                SLOT_ISOLATE: begin
                    state_q <= SLOT_DRAIN;
                end

                SLOT_DRAIN: begin
                    if (inflight_cnt_i == 8'd0) begin
                        zero_cnt_q          <= ZEROIZE_CYCLES[7:0];
                        iotinval_pd_valid_o <= 1'b1; // Purge ALL TLB mappings for old tenant!
                        iotinval_pd_id_o    <= pd_id_q;
                        state_q             <= SLOT_ZEROIZE;
                    end
                end

                SLOT_ZEROIZE: begin
                    if (zero_cnt_q <= 8'd1) begin
                        state_q <= SLOT_RECONFIG;
                    end else begin
                        zero_cnt_q <= zero_cnt_q - 8'd1;
                    end
                end

                SLOT_RECONFIG: begin
                    if (pr_done_i) begin
                        state_q <= SLOT_VERIFY;
                    end
                end

                SLOT_VERIFY: begin
                    if (pr_auth_tag_i == exp_tag_q) begin
                        pd_id_q <= next_pd_q;
                        state_q <= SLOT_ACTIVE;
                    end else begin
                        // Bitstream authentication failed -> quarantine slot!
                        state_q <= SLOT_FAULT;
                    end
                end

                SLOT_FAULT: begin
                    if (cmd_reconfig_i) begin
                        next_pd_q <= cmd_new_pd_id_i;
                        exp_tag_q <= cmd_expected_tag_i;
                        state_q   <= SLOT_ZEROIZE;
                        zero_cnt_q <= ZEROIZE_CYCLES[7:0];
                    end
                end
            endcase
        end
    end

`ifdef FORMAL
    always_comb begin
        if (rst_n) begin
            // 1. Unforgeable hardware-stamped pd_id (tenant cannot spoof pd_id)
            assert (shell_req_o.pd_id == active_pd_id_o);
            // 2. Complete boundary clamp whenever slot is not SLOT_ACTIVE
            if (state_q != SLOT_ACTIVE) begin
                assert (shell_req_valid_o == 1'b0);
                assert (slot_req_ready_o == 1'b0);
            end
            // 3. Slot held strictly in reset during IDLE/ZEROIZE/RECONFIG/VERIFY/FAULT
            if (state_q == SLOT_IDLE || state_q == SLOT_ZEROIZE ||
                state_q == SLOT_RECONFIG || state_q == SLOT_VERIFY || state_q == SLOT_FAULT) begin
                assert (slot_rst_n_o == 1'b0);
            end
            // 4. Zeroize strictly matches SLOT_ZEROIZE
            assert (slot_zeroize_o == (state_q == SLOT_ZEROIZE));
        end
    end
`endif

endmodule
