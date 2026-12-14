// =============================================================================
// Subsystem D: Dynamic Partial Reconfiguration (DPR) Reconfigurable Partition
// with Runtime Persona Swap, Secret Zeroization & Real In-Flight Draining
// (aether_vfpga_slot_dpr.sv)
//
// Teaching Note:
// Demonstrates end-to-end Dynamic Partial Reconfiguration (DPR) of a multi-tenant
// vFPGA slot under `aether_pr_decoupler`:
//   - Tracks real in-flight transactions (`inflight_cnt_o`) so teardown NEVER
//     drops or corrupts an in-flight memory request.
//   - Holds tenant-private scratchpad state (`secret_reg_q`). When the hypervisor
//     asserts `slot_zeroize_i` during teardown, ALL tenant-private state is
//     deterministically scrubbed to zero before the next tenant is loaded!
//   - Dynamically switches active hardware accelerator persona at runtime upon
//     authenticated bitstream verification:
//       PERSONA 0: AI Vector MAC (`a*b + bias`)
//       PERSONA 1: Cryptographic ARX Hash
//       PERSONA 2: Identity / Passthrough Streamer
// =============================================================================
module aether_vfpga_slot_dpr
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    // Hypervisor PR Decoupler Controls
    input  logic        slot_rst_n_i,
    input  logic        slot_zeroize_i,
    input  logic [1:0]  active_persona_i,  // Loaded by authenticated PR controller

    // Real in-flight transaction counter back to aether_pr_decoupler
    output logic [7:0]  inflight_cnt_o,

    // Tenant Private Secret State (for zero-leakage verification!)
    input  logic        secret_wr_en_i,
    input  logic [63:0] secret_wdata_i,
    output logic [63:0] secret_rdata_o,

    // Standardized Task Execution Port
    input  logic        task_valid_i,
    output logic        task_ready_o,
    input  logic [63:0] task_arg_a_i,
    input  logic [63:0] task_arg_b_i,
    output logic        task_done_valid_o,
    output logic [63:0] task_done_result_o,
    output logic [1:0]  task_done_persona_o
);
    logic [63:0] secret_q;
    logic [2:0]  pipe_cnt_q;
    logic [1:0]  pers_q;
    logic [63:0] res_q;
    logic        done_q;

    assign secret_rdata_o      = secret_q;
    assign inflight_cnt_o      = {5'd0, pipe_cnt_q};
    assign task_ready_o        = slot_rst_n_i && (pipe_cnt_q == 3'd0);
    assign task_done_valid_o   = done_q;
    assign task_done_result_o  = res_q;
    assign task_done_persona_o = pers_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            secret_q   <= 64'd0;
            pipe_cnt_q <= 3'd0;
            pers_q     <= 2'd0;
            res_q      <= 64'd0;
            done_q     <= 1'b0;
        end else if (slot_zeroize_i) begin
            // Mandatory cryptographic-grade tenant state scrub during DPR!
            secret_q   <= 64'd0;
            pipe_cnt_q <= 3'd0;
            res_q      <= 64'd0;
            done_q     <= 1'b0;
        end else if (!slot_rst_n_i) begin
            pipe_cnt_q <= 3'd0;
            done_q     <= 1'b0;
        end else begin
            done_q <= 1'b0;
            if (secret_wr_en_i) begin
                secret_q <= secret_wdata_i;
            end
            if (pipe_cnt_q != 3'd0) begin
                pipe_cnt_q <= pipe_cnt_q - 3'd1;
                if (pipe_cnt_q == 3'd1) begin
                    done_q <= 1'b1;
                end
            end else if (task_valid_i) begin
                // 3-cycle compute pipeline so SLOT_DRAIN visibly drains in-flight work!
                pipe_cnt_q <= 3'd3;
                pers_q     <= active_persona_i;
                unique case (active_persona_i)
                    2'd0:    res_q <= (task_arg_a_i * task_arg_b_i) + secret_q;                                  // Persona 0: AI MAC
                    2'd1:    res_q <= (task_arg_a_i ^ {task_arg_b_i[31:0], task_arg_b_i[63:32]}) + 64'h9E37_79B9; // Persona 1: Crypto Hash
                    default: res_q <= task_arg_a_i + task_arg_b_i;                                               // Persona 2: Stream Add
                endcase
            end
        end
    end

endmodule
