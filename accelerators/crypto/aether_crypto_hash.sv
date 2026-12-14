// =============================================================================
// Accelerator 2: Cryptographic ARX Hash/Verify Engine (aether_crypto_hash.sv)
// Attached to Subsystem C Dispatch Lane ENG_CRYPTO (Lane 2)
//
// Teaching Note:
// Supports autonomous blockchain transaction hashing/replay verification (Demo F)
// and authenticated state digesting in 4 pipelined ARX (Add-Rotate-XOR) rounds.
// =============================================================================
module aether_crypto_hash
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
    logic        busy_q, done_q;
    logic [2:0]  round_q;
    task_id_t    tid_q;
    pd_id_t      pd_q;
    logic [63:0] v0_q, v1_q;

    assign disp_ready_o = !busy_q && !done_q;
    assign done_valid_o = done_q;

    always_comb begin
        done_o             = '0;
        done_o.task_id     = tid_q;
        done_o.pd_id       = pd_q;
        done_o.engine      = ENG_CRYPTO;
        done_o.status      = 4'd0;
        done_o.exec_cycles = 16'd4;
        done_o.result      = v0_q ^ v1_q;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy_q  <= 1'b0;
            done_q  <= 1'b0;
            round_q <= 3'd0;
            tid_q   <= '0;
            pd_q    <= '0;
            v0_q    <= 64'd0;
            v1_q    <= 64'd0;
        end else begin
            if (done_q && done_ready_i) begin
                done_q <= 1'b0;
            end
            if (!busy_q && !done_q && disp_valid_i) begin
                busy_q  <= 1'b1;
                round_q <= 3'd4;
                tid_q   <= disp_id_i;
                pd_q    <= disp_desc_i.pd_id;
                v0_q    <= 64'h736F_6D65_7073_6575 ^ {16'd0, disp_desc_i.src_va};
                v1_q    <= 64'h646F_7261_6E64_6F6D ^ {16'd0, disp_desc_i.arg0};
            end else if (busy_q) begin
                logic [63:0] n0, n1;
                n0   = v0_q + v1_q;
                n1   = {v1_q[50:0], v1_q[63:51]} ^ n0;
                v0_q <= {n0[31:0], n0[63:32]};
                v1_q <= n1;
                if (round_q == 3'd1) begin
                    busy_q <= 1'b0;
                    done_q <= 1'b1;
                end else begin
                    round_q <= round_q - 3'd1;
                end
            end
        end
    end

endmodule
