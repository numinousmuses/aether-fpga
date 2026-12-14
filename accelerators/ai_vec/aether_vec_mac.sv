// =============================================================================
// Accelerator 1: AI Vector / Dot-Product MAC Engine (aether_vec_mac.sv)
// Attached to Subsystem C Dispatch Lane ENG_AI_VEC (Lane 1)
//
// Teaching Note:
// Demonstrates AETHER's standardized accelerator contract:
//   - Receives 256-bit `task_desc_t` directly from Aether-Sched (zero host MMIO!)
//   - Executes pipelined DSP-friendly multiply-accumulate kernel in 3 cycles
//   - Emits `task_done_t` back to Aether-Sched, waking dependent DAG nodes in 1 cyc!
// =============================================================================
module aether_vec_mac
    import aether_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,

    input  logic        disp_valid_i,
    output logic        disp_ready_o,
    input  task_id_t    disp_id_i,
    input  task_desc_t  disp_desc_i,

    output logic        done_valid_o,
    input  logic        done_ready_i,
    output task_done_t  done_o
);
    typedef enum logic [1:0] {
        VEC_IDLE,
        VEC_MAC1,
        VEC_MAC2,
        VEC_DONE
    } vec_state_e;

    vec_state_e state_q;
    task_id_t   tid_q;
    pd_id_t     pd_q;
    logic [63:0] acc_q;
    logic [31:0] a0_q, a1_q, b0_q, b1_q;
    logic [15:0] cyc_q;

    assign disp_ready_o = (state_q == VEC_IDLE);
    assign done_valid_o = (state_q == VEC_DONE);

    always_comb begin
        done_o             = '0;
        done_o.task_id     = tid_q;
        done_o.pd_id       = pd_q;
        done_o.engine      = ENG_AI_VEC;
        done_o.status      = 4'd0;
        done_o.exec_cycles = cyc_q;
        done_o.result      = acc_q;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q <= VEC_IDLE;
            tid_q   <= '0;
            pd_q    <= '0;
            acc_q   <= 64'd0;
            a0_q    <= 32'd0;
            a1_q    <= 32'd0;
            b0_q    <= 32'd0;
            b1_q    <= 32'd0;
            cyc_q   <= 16'd0;
        end else begin
            unique case (state_q)
                VEC_IDLE: begin
                    if (disp_valid_i) begin
                        tid_q   <= disp_id_i;
                        pd_q    <= disp_desc_i.pd_id;
                        // Unpack 2x 24-bit vector lanes from src_va & arg0 (maps to DSP48E2!)
                        a0_q    <= {8'd0, disp_desc_i.src_va[23:0]};
                        a1_q    <= {8'd0, disp_desc_i.src_va[47:24]};
                        b0_q    <= {8'd0, disp_desc_i.arg0[23:0]};
                        b1_q    <= {8'd0, disp_desc_i.arg0[47:24]};
                        acc_q   <= {32'd0, disp_desc_i.length}; // Bias term
                        cyc_q   <= 16'd1;
                        state_q <= VEC_MAC1;
                    end
                end
                VEC_MAC1: begin
                    acc_q   <= acc_q + ({32'd0, a0_q} * {32'd0, b0_q});
                    cyc_q   <= cyc_q + 16'd1;
                    state_q <= VEC_MAC2;
                end
                VEC_MAC2: begin
                    acc_q   <= acc_q + ({32'd0, a1_q} * {32'd0, b1_q});
                    cyc_q   <= cyc_q + 16'd1;
                    state_q <= VEC_DONE;
                end
                VEC_DONE: begin
                    if (done_ready_i) state_q <= VEC_IDLE;
                end
            endcase
        end
    end

endmodule
