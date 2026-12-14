"""
Lightweight RV64IMA + Zicsr + X_AETHER Assembler & Golden Reference Simulator.
Used for cycle-by-cycle differential verification of Subsystem A (Aether-RV64).
"""
MASK64 = (1 << 64) - 1
MASK32 = (1 << 32) - 1


def s64(x: int) -> int:
    x &= MASK64
    return x - (1 << 64) if (x & (1 << 63)) else x


def s32(x: int) -> int:
    x &= MASK32
    return x - (1 << 32) if (x & (1 << 31)) else x


def enc_r(opcode, rd, f3, rs1, rs2, f7):
    return ((f7 & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def enc_i(opcode, rd, f3, rs1, imm):
    return ((imm & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def enc_s(opcode, f3, rs1, rs2, imm):
    imm &= 0xFFF
    return (((imm >> 5) & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | ((imm & 0x1F) << 7) | (opcode & 0x7F)


def enc_b(opcode, f3, rs1, rs2, imm):
    imm &= 0x1FFF
    b12 = (imm >> 12) & 1
    b10_5 = (imm >> 5) & 0x3F
    b4_1 = (imm >> 1) & 0xF
    b11 = (imm >> 11) & 1
    return (b12 << 31) | (b10_5 << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | (b4_1 << 8) | (b11 << 7) | (opcode & 0x7F)


def enc_u(opcode, rd, imm20):
    return ((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def enc_j(opcode, rd, imm):
    imm &= 0x1FFFFF
    b20 = (imm >> 20) & 1
    b10_1 = (imm >> 1) & 0x3FF
    b11 = (imm >> 11) & 1
    b19_12 = (imm >> 12) & 0xFF
    return (b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


# Convenient instruction builders
ADDI  = lambda rd, rs1, imm: enc_i(0x13, rd, 0, rs1, imm)
XORI  = lambda rd, rs1, imm: enc_i(0x13, rd, 4, rs1, imm)
ORI   = lambda rd, rs1, imm: enc_i(0x13, rd, 6, rs1, imm)
ANDI  = lambda rd, rs1, imm: enc_i(0x13, rd, 7, rs1, imm)
SLLI  = lambda rd, rs1, sh:  enc_i(0x13, rd, 1, rs1, sh & 0x3F)
SRLI  = lambda rd, rs1, sh:  enc_i(0x13, rd, 5, rs1, sh & 0x3F)
ADD   = lambda rd, rs1, rs2: enc_r(0x33, rd, 0, rs1, rs2, 0x00)
SUB   = lambda rd, rs1, rs2: enc_r(0x33, rd, 0, rs1, rs2, 0x20)
XOR   = lambda rd, rs1, rs2: enc_r(0x33, rd, 4, rs1, rs2, 0x00)
OR    = lambda rd, rs1, rs2: enc_r(0x33, rd, 6, rs1, rs2, 0x00)
AND   = lambda rd, rs1, rs2: enc_r(0x33, rd, 7, rs1, rs2, 0x00)
SLT   = lambda rd, rs1, rs2: enc_r(0x33, rd, 2, rs1, rs2, 0x00)
MUL   = lambda rd, rs1, rs2: enc_r(0x33, rd, 0, rs1, rs2, 0x01)
DIV   = lambda rd, rs1, rs2: enc_r(0x33, rd, 4, rs1, rs2, 0x01)
REM   = lambda rd, rs1, rs2: enc_r(0x33, rd, 6, rs1, rs2, 0x01)
ADDW  = lambda rd, rs1, rs2: enc_r(0x3B, rd, 0, rs1, rs2, 0x00)
LUI   = lambda rd, imm20:    enc_u(0x37, rd, imm20)
LD    = lambda rd, rs1, imm: enc_i(0x03, rd, 3, rs1, imm)
LW    = lambda rd, rs1, imm: enc_i(0x03, rd, 2, rs1, imm)
SD    = lambda rs2, rs1, imm: enc_s(0x23, 3, rs1, rs2, imm)
SW    = lambda rs2, rs1, imm: enc_s(0x23, 2, rs1, rs2, imm)
BEQ   = lambda rs1, rs2, imm: enc_b(0x63, 0, rs1, rs2, imm)
BNE   = lambda rs1, rs2, imm: enc_b(0x63, 1, rs1, rs2, imm)
BLT   = lambda rs1, rs2, imm: enc_b(0x63, 4, rs1, rs2, imm)
JAL   = lambda rd, imm:      enc_j(0x6F, rd, imm)
JALR  = lambda rd, rs1, imm: enc_i(0x67, rd, 0, rs1, imm)
AMOADD_D = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x00)
CSRRW = lambda rd, csr, rs1: enc_i(0x73, rd, 1, rs1, csr)
CSRRS = lambda rd, csr, rs1: enc_i(0x73, rd, 2, rs1, csr)
ECALL = lambda: 0x00000073
MRET  = lambda: 0x30200073
NOP   = lambda: ADDI(0, 0, 0)

# Custom X_AETHER ISA (opcode = 0x0B)
AETHER_SUBMIT = lambda rd, rs1, rs2: enc_r(0x0B, rd, 0, rs1, rs2, 0x00)
AETHER_POLL   = lambda rd, rs1:      enc_r(0x0B, rd, 1, rs1, 0,   0x00)
AETHER_WAIT   = lambda rd, rs1:      enc_r(0x0B, rd, 2, rs1, 0,   0x00)
AETHER_CAP    = lambda rd, rs1:      enc_r(0x0B, rd, 3, rs1, 0,   0x00)
