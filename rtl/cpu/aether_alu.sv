// =============================================================================
// Subsystem A: 64-bit RV64I/Word ALU (aether_alu.sv)
//
// Teaching Note:
// Uses Xilinx CARRY8-friendly adder/subtractor structure and shares the 64-bit
// barrel shifter for both 64-bit and 32-bit (*W) RV64 operations.
// =============================================================================
module aether_alu
    import aether_cpu_pkg::*;
(
    input  alu_op_e     op_i,
    input  logic        is_word_i,
    input  logic [63:0] a_i,
    input  logic [63:0] b_i,
    output logic [63:0] res_o
);
    logic [63:0] raw_res;
    wire  [5:0]  shamt   = is_word_i ? {1'b0, b_i[4:0]} : b_i[5:0];
    wire  [31:0] a32     = a_i[31:0];
    wire signed [31:0] sra32 = $signed(a32) >>> shamt[4:0];
    wire signed [63:0] sra64 = $signed(a_i) >>> shamt;

    always_comb begin
        unique case (op_i)
            ALU_ADD:    raw_res = a_i + b_i;
            ALU_SUB:    raw_res = a_i - b_i;
            ALU_SLL:    raw_res = is_word_i ? {32'b0, (a32 << shamt[4:0])} : (a_i << shamt);
            ALU_SLT:    raw_res = ($signed(a_i) < $signed(b_i)) ? 64'd1 : 64'd0;
            ALU_SLTU:   raw_res = (a_i < b_i) ? 64'd1 : 64'd0;
            ALU_XOR:    raw_res = a_i ^ b_i;
            ALU_SRL:    raw_res = is_word_i ? {32'b0, (a32 >> shamt[4:0])} : (a_i >> shamt);
            ALU_SRA:    raw_res = is_word_i ? {{32{sra32[31]}}, sra32} : sra64;
            ALU_OR:     raw_res = a_i | b_i;
            ALU_AND:    raw_res = a_i & b_i;
            ALU_PASS_B: raw_res = b_i;
            default:    raw_res = 64'd0;
        endcase

        res_o = is_word_i ? {{32{raw_res[31]}}, raw_res[31:0]} : raw_res;
    end

endmodule
