// =============================================================================
// Subsystem A: Aether-RV64 Internal Microarchitecture Package (aether_cpu_pkg.sv)
//
// Teaching Note:
// Separating ISA opcodes and decoded micro-op structs cleanly lets both Lane 0
// and Lane 1 share an identical decode helper while keeping pipeline stage
// registers concise and easy to pipeline-balance for 400 MHz FPGA Fmax.
// =============================================================================
package aether_cpu_pkg;

    // RISC-V Base Opcodes (bits [6:0])
    localparam logic [6:0] OP_LUI     = 7'b0110111;
    localparam logic [6:0] OP_AUIPC   = 7'b0010111;
    localparam logic [6:0] OP_JAL     = 7'b1101111;
    localparam logic [6:0] OP_JALR    = 7'b1100111;
    localparam logic [6:0] OP_BRANCH  = 7'b1100011;
    localparam logic [6:0] OP_LOAD    = 7'b0000011;
    localparam logic [6:0] OP_STORE   = 7'b0100011;
    localparam logic [6:0] OP_IMM     = 7'b0010011;
    localparam logic [6:0] OP_IMM32   = 7'b0011011;
    localparam logic [6:0] OP_REG     = 7'b0110011;
    localparam logic [6:0] OP_REG32   = 7'b0111011;
    localparam logic [6:0] OP_FENCE   = 7'b0001111;
    localparam logic [6:0] OP_SYSTEM  = 7'b1110011;
    localparam logic [6:0] OP_AMO     = 7'b0101111;
    localparam logic [6:0] OP_AETHER  = 7'b0001011; // Custom-0: X_AETHER accel ISA

    typedef enum logic [3:0] {
        ALU_ADD  = 4'd0,
        ALU_SUB  = 4'd1,
        ALU_SLL  = 4'd2,
        ALU_SLT  = 4'd3,
        ALU_SLTU = 4'd4,
        ALU_XOR  = 4'd5,
        ALU_SRL  = 4'd6,
        ALU_SRA  = 4'd7,
        ALU_OR   = 4'd8,
        ALU_AND  = 4'd9,
        ALU_PASS_B = 4'd10
    } alu_op_e;

    typedef struct packed {
        logic        valid;
        logic [63:0] pc;
        logic [31:0] insn;
        logic [6:0]  opcode;
        logic [4:0]  rd;
        logic [4:0]  rs1;
        logic [4:0]  rs2;
        logic [2:0]  funct3;
        logic [6:0]  funct7;
        logic [63:0] imm;
        alu_op_e     alu_op;
        logic        is_word;      // RV64 *W 32-bit sign-extended op
        logic        use_imm;
        logic        use_pc;
        logic        rd_we;
        logic        uses_rs1;
        logic        uses_rs2;
        logic        is_branch;
        logic        is_jal;
        logic        is_jalr;
        logic        is_load;
        logic        is_store;
        logic        is_muldiv;
        logic        is_amo;
        logic        is_csr;
        logic        is_system;
        logic        is_aether;
        logic        illegal;
    } decoded_uop_t;

    // Pure combinational RV64IMAC+Zicsr+X_AETHER instruction decoder
    function automatic decoded_uop_t decode_rv64(
        input logic        valid,
        input logic [63:0] pc,
        input logic [31:0] insn
    );
        decoded_uop_t u;
        logic [6:0] op;
        logic [2:0] f3;
        logic [6:0] f7;
        logic [63:0] imm_i, imm_s, imm_b, imm_u, imm_j;

        u = '0;
        u.valid  = valid;
        u.pc     = pc;
        u.insn   = insn;
        op       = insn[6:0];
        f3       = insn[14:12];
        f7       = insn[31:25];
        u.opcode = op;
        u.rd     = insn[11:7];
        u.rs1    = insn[19:15];
        u.rs2    = insn[24:20];
        u.funct3 = f3;
        u.funct7 = f7;

        imm_i = {{52{insn[31]}}, insn[31:20]};
        imm_s = {{52{insn[31]}}, insn[31:25], insn[11:7]};
        imm_b = {{51{insn[31]}}, insn[31], insn[7], insn[30:25], insn[11:8], 1'b0};
        imm_u = {{32{insn[31]}}, insn[31:12], 12'b0};
        imm_j = {{43{insn[31]}}, insn[31], insn[19:12], insn[20], insn[30:21], 1'b0};

        if (!valid) return u;

        unique case (op)
            OP_LUI: begin
                u.imm    = imm_u;
                u.alu_op = ALU_PASS_B;
                u.use_imm = 1'b1;
                u.rd_we  = (u.rd != 5'd0);
            end
            OP_AUIPC: begin
                u.imm     = imm_u;
                u.alu_op  = ALU_ADD;
                u.use_pc  = 1'b1;
                u.use_imm = 1'b1;
                u.rd_we   = (u.rd != 5'd0);
            end
            OP_JAL: begin
                u.imm    = imm_j;
                u.is_jal = 1'b1;
                u.rd_we  = (u.rd != 5'd0);
            end
            OP_JALR: begin
                u.imm      = imm_i;
                u.is_jalr  = 1'b1;
                u.uses_rs1 = 1'b1;
                u.rd_we    = (u.rd != 5'd0);
            end
            OP_BRANCH: begin
                u.imm       = imm_b;
                u.is_branch = 1'b1;
                u.uses_rs1  = 1'b1;
                u.uses_rs2  = 1'b1;
            end
            OP_LOAD: begin
                u.imm      = imm_i;
                u.is_load  = 1'b1;
                u.uses_rs1 = 1'b1;
                u.use_imm  = 1'b1;
                u.alu_op   = ALU_ADD;
                u.rd_we    = (u.rd != 5'd0);
            end
            OP_STORE: begin
                u.imm      = imm_s;
                u.is_store = 1'b1;
                u.uses_rs1 = 1'b1;
                u.uses_rs2 = 1'b1;
                u.use_imm  = 1'b1;
                u.alu_op   = ALU_ADD;
            end
            OP_IMM, OP_IMM32: begin
                u.imm      = imm_i;
                u.is_word  = (op == OP_IMM32);
                u.uses_rs1 = 1'b1;
                u.use_imm  = 1'b1;
                u.rd_we    = (u.rd != 5'd0);
                unique case (f3)
                    3'b000: u.alu_op = ALU_ADD;
                    3'b010: u.alu_op = ALU_SLT;
                    3'b011: u.alu_op = ALU_SLTU;
                    3'b100: u.alu_op = ALU_XOR;
                    3'b110: u.alu_op = ALU_OR;
                    3'b111: u.alu_op = ALU_AND;
                    3'b001: u.alu_op = ALU_SLL;
                    3'b101: u.alu_op = insn[30] ? ALU_SRA : ALU_SRL;
                endcase
            end
            OP_REG, OP_REG32: begin
                u.is_word  = (op == OP_REG32);
                u.uses_rs1 = 1'b1;
                u.uses_rs2 = 1'b1;
                u.rd_we    = (u.rd != 5'd0);
                if (f7 == 7'b0000001) begin
                    u.is_muldiv = 1'b1;
                end else begin
                    unique case (f3)
                        3'b000: u.alu_op = insn[30] ? ALU_SUB : ALU_ADD;
                        3'b001: u.alu_op = ALU_SLL;
                        3'b010: u.alu_op = ALU_SLT;
                        3'b011: u.alu_op = ALU_SLTU;
                        3'b100: u.alu_op = ALU_XOR;
                        3'b101: u.alu_op = insn[30] ? ALU_SRA : ALU_SRL;
                        3'b110: u.alu_op = ALU_OR;
                        3'b111: u.alu_op = ALU_AND;
                    endcase
                end
            end
            OP_AMO: begin
                u.is_amo   = 1'b1;
                u.uses_rs1 = 1'b1;
                u.uses_rs2 = 1'b1;
                u.rd_we    = (u.rd != 5'd0);
            end
            OP_FENCE: begin
                // Treated as ordered pipeline barrier
                u.is_system = 1'b0;
            end
            OP_SYSTEM: begin
                if (f3 != 3'b000) begin
                    u.is_csr   = 1'b1;
                    u.uses_rs1 = !f3[2]; // CSRRWI/SI/CI use zimm in rs1 field
                    u.rd_we    = (u.rd != 5'd0);
                    u.imm      = {52'b0, insn[31:20]}; // CSR address
                end else begin
                    u.is_system = 1'b1; // ECALL, EBREAK, MRET, SRET, SFENCE.VMA
                end
            end
            OP_AETHER: begin
                // Custom-0 X_AETHER: direct hardware scheduler & capability ISA
                u.is_aether = 1'b1;
                u.uses_rs1  = 1'b1;
                u.uses_rs2  = (f3 == 3'b000); // aether.submit uses rs1 + rs2
                u.rd_we     = (u.rd != 5'd0);
            end
            default: begin
                u.illegal = 1'b1;
            end
        endcase
        return u;
    endfunction

endpackage
