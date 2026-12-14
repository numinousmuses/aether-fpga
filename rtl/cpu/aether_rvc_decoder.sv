// =============================================================================
// Subsystem A: RV64C (16-bit Compressed) Instruction Expander (aether_rvc_decoder.sv)
//
// Teaching Note:
// The RISC-V "C" (Zca) extension encodes the most frequent instructions in 16 bits,
// shrinking code footprint by ~25-30% and allowing a 64-bit fetch bus to pull up to
// FOUR instructions per cycle!
//
// Rather than duplicating decode/execute logic for 16-bit opcodes, an FPGA-native
// core expands any 16-bit parcel (`parcel_i[1:0] != 2'b11`) combinationally into
// its exact 32-bit RV64I equivalent right before `decode_rv64()`.
// Covers all standard RV64C integer/load/store/branch/jump instructions
// (Quadrants 0, 1, and 2 per RISC-V Unprivileged Spec Section 16).
// =============================================================================
module aether_rvc_decoder (
    input  logic [31:0] raw32_i,      // 32 bits starting at PC (only [15:0] used if RVC)
    output logic        is_rvc_o,     // 1 = 16-bit compressed instruction (PC += 2)
    output logic [31:0] expanded_o,   // Canonical 32-bit RV64I instruction
    output logic        illegal_o     // 1 = reserved / illegal RVC encoding
);
    wire [15:0] c   = raw32_i[15:0];
    wire [1:0]  op  = c[1:0];
    wire [2:0]  f3  = c[15:13];
    wire [4:0]  rd  = c[11:7];
    wire [4:0]  rs1 = c[11:7];
    wire [4:0]  rs2 = c[6:2];
    wire [4:0]  rdp  = {2'b01, c[4:2]};   // x8..x15
    wire [4:0]  rs1p = {2'b01, c[9:7]};   // x8..x15
    wire [4:0]  rs2p = {2'b01, c[4:2]};   // x8..x15

    assign is_rvc_o = (op != 2'b11);

    // Helpers to build canonical 32-bit RISC-V encodings cleanly
    function automatic logic [31:0] enc_i(
        input logic [11:0] imm, input logic [4:0] r1, input logic [2:0] fn3,
        input logic [4:0] dst, input logic [6:0] opc
    );
        return {imm, r1, fn3, dst, opc};
    endfunction

    function automatic logic [31:0] enc_r(
        input logic [6:0] fn7, input logic [4:0] r2, input logic [4:0] r1,
        input logic [2:0] fn3, input logic [4:0] dst, input logic [6:0] opc
    );
        return {fn7, r2, r1, fn3, dst, opc};
    endfunction

    function automatic logic [31:0] enc_s(
        input logic [11:0] imm, input logic [4:0] r2, input logic [4:0] r1, input logic [2:0] fn3
    );
        return {imm[11:5], r2, r1, fn3, imm[4:0], 7'b0100011};
    endfunction

    function automatic logic [31:0] enc_b(
        input logic [12:0] imm, input logic [4:0] r2, input logic [4:0] r1, input logic [2:0] fn3
    );
        return {imm[12], imm[10:5], r2, r1, fn3, imm[4:1], imm[11], 7'b1100011};
    endfunction

    function automatic logic [31:0] enc_j(input logic [20:0] imm, input logic [4:0] dst);
        return {imm[20], imm[10:1], imm[11], imm[19:12], dst, 7'b1101111};
    endfunction

    always_comb begin
        expanded_o = raw32_i;
        illegal_o  = 1'b0;

        if (is_rvc_o) begin
            expanded_o = 32'h0000_0000;
            illegal_o  = 1'b1;

            unique case (op)
                // -------------------------------------------------------------
                // Quadrant 0 (op == 2'b00)
                // -------------------------------------------------------------
                2'b00: begin
                    case (f3)
                        3'b000: begin // C.ADDI4SPN: addi rd', x2, nzuimm
                            logic [9:0] nzuimm;
                            nzuimm = {c[10:7], c[12:11], c[5], c[6], 2'b00};
                            if (nzuimm != 10'd0) begin
                                expanded_o = enc_i({2'b00, nzuimm}, 5'd2, 3'b000, rdp, 7'b0010011);
                                illegal_o  = 1'b0;
                            end
                        end
                        3'b010: begin // C.LW: lw rd', uimm(rs1')
                            logic [11:0] uimm;
                            uimm       = {5'd0, c[5], c[12:10], c[6], 2'b00};
                            expanded_o = enc_i(uimm, rs1p, 3'b010, rdp, 7'b0000011);
                            illegal_o  = 1'b0;
                        end
                        3'b011: begin // C.LD: ld rd', uimm(rs1')
                            logic [11:0] uimm;
                            uimm       = {4'd0, c[6:5], c[12:10], 3'b000};
                            expanded_o = enc_i(uimm, rs1p, 3'b011, rdp, 7'b0000011);
                            illegal_o  = 1'b0;
                        end
                        3'b110: begin // C.SW: sw rs2', uimm(rs1')
                            logic [11:0] uimm;
                            uimm       = {5'd0, c[5], c[12:10], c[6], 2'b00};
                            expanded_o = enc_s(uimm, rs2p, rs1p, 3'b010);
                            illegal_o  = 1'b0;
                        end
                        3'b111: begin // C.SD: sd rs2', uimm(rs1')
                            logic [11:0] uimm;
                            uimm       = {4'd0, c[6:5], c[12:10], 3'b000};
                            expanded_o = enc_s(uimm, rs2p, rs1p, 3'b011);
                            illegal_o  = 1'b0;
                        end
                        default: ;
                    endcase
                end

                // -------------------------------------------------------------
                // Quadrant 1 (op == 2'b01)
                // -------------------------------------------------------------
                2'b01: begin
                    case (f3)
                        3'b000: begin // C.NOP / C.ADDI
                            logic [11:0] imm;
                            imm        = {{7{c[12]}}, c[6:2]};
                            expanded_o = enc_i(imm, rd, 3'b000, rd, 7'b0010011);
                            illegal_o  = 1'b0;
                        end
                        3'b001: begin // C.ADDIW (RV64)
                            logic [11:0] imm;
                            imm = {{7{c[12]}}, c[6:2]};
                            if (rd != 5'd0) begin
                                expanded_o = enc_i(imm, rd, 3'b000, rd, 7'b0011011);
                                illegal_o  = 1'b0;
                            end
                        end
                        3'b010: begin // C.LI: addi rd, x0, imm
                            logic [11:0] imm;
                            imm        = {{7{c[12]}}, c[6:2]};
                            expanded_o = enc_i(imm, 5'd0, 3'b000, rd, 7'b0010011);
                            illegal_o  = 1'b0;
                        end
                        3'b011: begin // C.ADDI16SP (rd==2) / C.LUI (rd!=0,2)
                            if (rd == 5'd2) begin
                                logic [11:0] imm16;
                                imm16 = {{3{c[12]}}, c[4:3], c[5], c[2], c[6], 4'b0000};
                                if (imm16 != 12'd0) begin
                                    expanded_o = enc_i(imm16, 5'd2, 3'b000, 5'd2, 7'b0010011);
                                    illegal_o  = 1'b0;
                                end
                            end else if (rd != 5'd0) begin
                                logic [19:0] uimm20;
                                uimm20 = {{15{c[12]}}, c[6:2]};
                                if (uimm20 != 20'd0) begin
                                    expanded_o = {uimm20, rd, 7'b0110111};
                                    illegal_o  = 1'b0;
                                end
                            end
                        end
                        3'b100: begin // ALU ops on rs1'/rd'
                            logic [5:0]  shamt;
                            logic [11:0] imm;
                            shamt = {c[12], c[6:2]};
                            imm   = {{7{c[12]}}, c[6:2]};
                            case (c[11:10])
                                2'b00: begin // C.SRLI
                                    expanded_o = enc_i({6'b000000, shamt}, rs1p, 3'b101, rs1p, 7'b0010011);
                                    illegal_o  = 1'b0;
                                end
                                2'b01: begin // C.SRAI
                                    expanded_o = enc_i({6'b010000, shamt}, rs1p, 3'b101, rs1p, 7'b0010011);
                                    illegal_o  = 1'b0;
                                end
                                2'b10: begin // C.ANDI
                                    expanded_o = enc_i(imm, rs1p, 3'b111, rs1p, 7'b0010011);
                                    illegal_o  = 1'b0;
                                end
                                2'b11: begin
                                    case ({c[12], c[6:5]})
                                        3'b000: begin expanded_o = enc_r(7'b0100000, rs2p, rs1p, 3'b000, rs1p, 7'b0110011); illegal_o = 1'b0; end // C.SUB
                                        3'b001: begin expanded_o = enc_r(7'b0000000, rs2p, rs1p, 3'b100, rs1p, 7'b0110011); illegal_o = 1'b0; end // C.XOR
                                        3'b010: begin expanded_o = enc_r(7'b0000000, rs2p, rs1p, 3'b110, rs1p, 7'b0110011); illegal_o = 1'b0; end // C.OR
                                        3'b011: begin expanded_o = enc_r(7'b0000000, rs2p, rs1p, 3'b111, rs1p, 7'b0110011); illegal_o = 1'b0; end // C.AND
                                        3'b100: begin expanded_o = enc_r(7'b0100000, rs2p, rs1p, 3'b000, rs1p, 7'b0111011); illegal_o = 1'b0; end // C.SUBW
                                        3'b101: begin expanded_o = enc_r(7'b0000000, rs2p, rs1p, 3'b000, rs1p, 7'b0111011); illegal_o = 1'b0; end // C.ADDW
                                        default: ;
                                    endcase
                                end
                            endcase
                        end
                        3'b101: begin // C.J: jal x0, imm
                            logic [20:0] jimm;
                            jimm       = {{10{c[12]}}, c[8], c[10:9], c[6], c[7], c[2], c[11], c[5:3], 1'b0};
                            expanded_o = enc_j(jimm, 5'd0);
                            illegal_o  = 1'b0;
                        end
                        3'b110: begin // C.BEQZ: beq rs1', x0, imm
                            logic [12:0] bimm;
                            bimm       = {{5{c[12]}}, c[6:5], c[2], c[11:10], c[4:3], 1'b0};
                            expanded_o = enc_b(bimm, 5'd0, rs1p, 3'b000);
                            illegal_o  = 1'b0;
                        end
                        3'b111: begin // C.BNEZ: bne rs1', x0, imm
                            logic [12:0] bimm;
                            bimm       = {{5{c[12]}}, c[6:5], c[2], c[11:10], c[4:3], 1'b0};
                            expanded_o = enc_b(bimm, 5'd0, rs1p, 3'b001);
                            illegal_o  = 1'b0;
                        end
                    endcase
                end

                // -------------------------------------------------------------
                // Quadrant 2 (op == 2'b10)
                // -------------------------------------------------------------
                2'b10: begin
                    case (f3)
                        3'b000: begin // C.SLLI: slli rd, rd, shamt
                            logic [5:0] shamt;
                            shamt      = {c[12], c[6:2]};
                            expanded_o = enc_i({6'b000000, shamt}, rd, 3'b001, rd, 7'b0010011);
                            illegal_o  = 1'b0;
                        end
                        3'b010: begin // C.LWSP: lw rd, uimm(x2)
                            logic [11:0] uimm;
                            uimm = {4'd0, c[3:2], c[12], c[6:4], 2'b00};
                            if (rd != 5'd0) begin
                                expanded_o = enc_i(uimm, 5'd2, 3'b010, rd, 7'b0000011);
                                illegal_o  = 1'b0;
                            end
                        end
                        3'b011: begin // C.LDSP: ld rd, uimm(x2)
                            logic [11:0] uimm;
                            uimm = {3'd0, c[4:2], c[12], c[6:5], 3'b000};
                            if (rd != 5'd0) begin
                                expanded_o = enc_i(uimm, 5'd2, 3'b011, rd, 7'b0000011);
                                illegal_o  = 1'b0;
                            end
                        end
                        3'b100: begin
                            if (!c[12]) begin
                                if (rs2 == 5'd0) begin // C.JR: jalr x0, 0(rs1)
                                    if (rs1 != 5'd0) begin
                                        expanded_o = enc_i(12'd0, rs1, 3'b000, 5'd0, 7'b1100111);
                                        illegal_o  = 1'b0;
                                    end
                                end else begin // C.MV: add rd, x0, rs2
                                    expanded_o = enc_r(7'b0000000, rs2, 5'd0, 3'b000, rd, 7'b0110011);
                                    illegal_o  = 1'b0;
                                end
                            end else begin
                                if (rs1 == 5'd0 && rs2 == 5'd0) begin // C.EBREAK
                                    expanded_o = 32'h0010_0073;
                                    illegal_o  = 1'b0;
                                end else if (rs2 == 5'd0) begin // C.JALR: jalr x1, 0(rs1)
                                    expanded_o = enc_i(12'd0, rs1, 3'b000, 5'd1, 7'b1100111);
                                    illegal_o  = 1'b0;
                                end else begin // C.ADD: add rd, rd, rs2
                                    expanded_o = enc_r(7'b0000000, rs2, rd, 3'b000, rd, 7'b0110011);
                                    illegal_o  = 1'b0;
                                end
                            end
                        end
                        3'b110: begin // C.SWSP: sw rs2, uimm(x2)
                            logic [11:0] uimm;
                            uimm       = {4'd0, c[8:7], c[12:9], 2'b00};
                            expanded_o = enc_s(uimm, rs2, 5'd2, 3'b010);
                            illegal_o  = 1'b0;
                        end
                        3'b111: begin // C.SDSP: sd rs2, uimm(x2)
                            logic [11:0] uimm;
                            uimm       = {3'd0, c[9:7], c[12:10], 3'b000};
                            expanded_o = enc_s(uimm, rs2, 5'd2, 3'b011);
                            illegal_o  = 1'b0;
                        end
                        default: ;
                    endcase
                end

                default: ;
            endcase
        end
    end

endmodule
