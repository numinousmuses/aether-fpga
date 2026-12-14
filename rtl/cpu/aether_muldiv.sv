// =============================================================================
// Subsystem A: FPGA DSP-Mapped RV64M Multiply & Iterative Divide Unit (aether_muldiv.sv)
//
// Teaching Note:
// On UltraScale+/Versal, a 64x64 multiply decomposes cleanly into DSP48E2/DSP58
// slices with a 2-cycle registered pipeline (hitting 400+ MHz easily), whereas
// combinational 64-bit division would create a 60+ LUT-level timing disaster!
// Therefore:
//   - MUL/MULH/MULHSU/MULHU/MULW: 2-cycle pipelined DSP multiply
//   - DIV/DIVU/REM/REMU/DIVW/REMW: Non-blocking restoring radix-2 divider (65 cyc)
//     that cleanly handles RV64 spec corner cases (div-by-0, INT64_MIN / -1).
// =============================================================================
module aether_muldiv (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        req_valid_i,
    input  logic [2:0]  funct3_i,
    input  logic        is_word_i,
    input  logic [63:0] a_i,
    input  logic [63:0] b_i,

    output logic        busy_o,
    output logic        resp_valid_o,
    output logic [63:0] resp_data_o
);
    typedef enum logic [1:0] {
        MD_IDLE,
        MD_MUL_PIPE,
        MD_DIV_RUN,
        MD_DIV_DONE
    } md_state_e;

    md_state_e   state_q;
    logic [2:0]  f3_q;
    logic        is_word_q;
    logic [63:0] mul_res_q;

    // Iterative restoring divider registers
    logic [63:0] dividend_q, divisor_q, quot_q;
    logic [64:0] rem_q;
    logic        neg_quot_q, neg_rem_q;
    logic        div_special_q;
    logic [63:0] div_special_res_q;
    logic [6:0]  cnt_q;

    assign busy_o = (state_q != MD_IDLE);

    // Combinational operand preparation for start cycle
    logic signed [64:0] mul_a_ext, mul_b_ext;
    logic signed [129:0] mul_prod_full;
    always_comb begin
        logic a_signed, b_signed;
        a_signed = (funct3_i == 3'b001) || (funct3_i == 3'b010); // MULH, MULHSU
        b_signed = (funct3_i == 3'b001);                         // MULH
        mul_a_ext = {a_signed ? a_i[63] : 1'b0, a_i};
        mul_b_ext = {b_signed ? b_i[63] : 1'b0, b_i};
        mul_prod_full = mul_a_ext * mul_b_ext;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q           <= MD_IDLE;
            resp_valid_o      <= 1'b0;
            resp_data_o       <= 64'd0;
            f3_q              <= 3'd0;
            is_word_q         <= 1'b0;
            mul_res_q         <= 64'd0;
            dividend_q        <= 64'd0;
            divisor_q         <= 64'd0;
            quot_q            <= 64'd0;
            rem_q             <= 65'd0;
            neg_quot_q        <= 1'b0;
            neg_rem_q         <= 1'b0;
            div_special_q     <= 1'b0;
            div_special_res_q <= 64'd0;
            cnt_q             <= 7'd0;
        end else begin
            resp_valid_o <= 1'b0;

            unique case (state_q)
                MD_IDLE: begin
                    if (req_valid_i) begin
                        f3_q      <= funct3_i;
                        is_word_q <= is_word_i;
                        if (!funct3_i[2]) begin
                            // MUL / MULH / MULHSU / MULHU / MULW (2-cycle DSP pipeline)
                            logic [63:0] p_sel;
                            p_sel = (funct3_i == 3'b000) ? mul_prod_full[63:0] : mul_prod_full[127:64];
                            mul_res_q <= is_word_i ? {{32{p_sel[31]}}, p_sel[31:0]} : p_sel;
                            state_q   <= MD_MUL_PIPE;
                        end else begin
                            // DIV / DIVU / REM / REMU / *W
                            logic is_signed_div;
                            logic [63:0] op_a, op_b;
                            logic a_neg, b_neg;
                            is_signed_div = !funct3_i[0]; // 100=DIV, 110=REM
                            if (is_word_i) begin
                                op_a = is_signed_div ? {{32{a_i[31]}}, a_i[31:0]} : {32'b0, a_i[31:0]};
                                op_b = is_signed_div ? {{32{b_i[31]}}, b_i[31:0]} : {32'b0, b_i[31:0]};
                            end else begin
                                op_a = a_i;
                                op_b = b_i;
                            end

                            // RISC-V M-extension mandatory corner cases
                            if (op_b == 64'd0) begin
                                div_special_q     <= 1'b1;
                                div_special_res_q <= funct3_i[1] ? op_a : 64'hFFFF_FFFF_FFFF_FFFF;
                                state_q           <= MD_DIV_DONE;
                            end else if (is_signed_div &&
                                         ((!is_word_i && op_a == 64'h8000_0000_0000_0000 && op_b == 64'hFFFF_FFFF_FFFF_FFFF) ||
                                          ( is_word_i && op_a == 64'hFFFF_FFFF_8000_0000 && op_b == 64'hFFFF_FFFF_FFFF_FFFF))) begin
                                div_special_q     <= 1'b1;
                                div_special_res_q <= funct3_i[1] ? 64'd0 : op_a;
                                state_q           <= MD_DIV_DONE;
                            end else begin
                                div_special_q <= 1'b0;
                                a_neg         = is_signed_div && op_a[63];
                                b_neg         = is_signed_div && op_b[63];
                                dividend_q    <= a_neg ? (~op_a + 64'd1) : op_a;
                                divisor_q     <= b_neg ? (~op_b + 64'd1) : op_b;
                                neg_quot_q    <= a_neg ^ b_neg;
                                neg_rem_q     <= a_neg;
                                quot_q        <= 64'd0;
                                rem_q         <= 65'd0;
                                cnt_q         <= 7'd64;
                                state_q       <= MD_DIV_RUN;
                            end
                        end
                    end
                end

                MD_MUL_PIPE: begin
                    resp_valid_o <= 1'b1;
                    resp_data_o  <= mul_res_q;
                    state_q      <= MD_IDLE;
                end

                MD_DIV_RUN: begin
                    logic [64:0] trial_rem;
                    trial_rem = {rem_q[63:0], dividend_q[63]};
                    dividend_q <= {dividend_q[62:0], 1'b0};
                    if (trial_rem >= {1'b0, divisor_q}) begin
                        rem_q  <= trial_rem - {1'b0, divisor_q};
                        quot_q <= {quot_q[62:0], 1'b1};
                    end else begin
                        rem_q  <= trial_rem;
                        quot_q <= {quot_q[62:0], 1'b0};
                    end
                    if (cnt_q == 7'd1) begin
                        state_q <= MD_DIV_DONE;
                    end else begin
                        cnt_q <= cnt_q - 7'd1;
                    end
                end

                MD_DIV_DONE: begin
                    logic [63:0] final_q, final_r, raw_out;
                    if (div_special_q) begin
                        raw_out = div_special_res_q;
                    end else begin
                        final_q = neg_quot_q ? (~quot_q + 64'd1) : quot_q;
                        final_r = neg_rem_q  ? (~rem_q[63:0] + 64'd1) : rem_q[63:0];
                        raw_out = f3_q[1] ? final_r : final_q;
                    end
                    resp_valid_o <= 1'b1;
                    resp_data_o  <= is_word_q ? {{32{raw_out[31]}}, raw_out[31:0]} : raw_out;
                    state_q      <= MD_IDLE;
                end
            endcase
        end
    end

endmodule
