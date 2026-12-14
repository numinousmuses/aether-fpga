"""
Independent Golden RV64IMA + Zicsr + Privileged M/S/U Reference ISA Simulator.
Used for commit-by-commit differential verification & constrained-random fuzzing
of Subsystem A (Aether-RV64).
"""
MASK64 = (1 << 64) - 1
MASK32 = (1 << 32) - 1


def sext(val: int, bits: int) -> int:
    sign = 1 << (bits - 1)
    val &= (1 << bits) - 1
    return (val - (1 << bits)) if (val & sign) else val


def u64(val: int) -> int:
    return val & MASK64


def s64(val: int) -> int:
    return sext(val, 64)


def s32(val: int) -> int:
    return sext(val, 32)


def u32(val: int) -> int:
    return val & MASK32


def c_div_trunc(a: int, b: int) -> int:
    """RISC-V signed division truncates toward zero (unlike Python //)."""
    q = abs(a) // abs(b)
    return -q if ((a < 0) ^ (b < 0)) else q


def expand_rvc(raw32: int) -> tuple[bool, int]:
    """Expand a 16-bit RV64C (Zca) instruction to its canonical 32-bit RV64I encoding."""
    c = raw32 & 0xFFFF
    op = c & 0x3
    if op == 0x3:
        return False, raw32 & MASK32

    f3 = (c >> 13) & 0x7
    rd = (c >> 7) & 0x1F
    rs1 = rd
    rs2 = (c >> 2) & 0x1F
    rdp = 8 + ((c >> 2) & 0x7)
    rs1p = 8 + ((c >> 7) & 0x7)
    rs2p = 8 + ((c >> 2) & 0x7)

    def enc_i(imm, r1, fn3, dst, opc):
        return ((imm & 0xFFF) << 20) | (r1 << 15) | (fn3 << 12) | (dst << 7) | opc

    def enc_r(fn7, r2, r1, fn3, dst, opc):
        return (fn7 << 25) | (r2 << 20) | (r1 << 15) | (fn3 << 12) | (dst << 7) | opc

    def enc_s(imm, r2, r1, fn3):
        imm &= 0xFFF
        return ((imm >> 5) << 25) | (r2 << 20) | (r1 << 15) | (fn3 << 12) | ((imm & 0x1F) << 7) | 0x23

    def enc_b(imm, r2, r1, fn3):
        imm &= 0x1FFF
        return (
            (((imm >> 12) & 1) << 31)
            | (((imm >> 5) & 0x3F) << 25)
            | (r2 << 20)
            | (r1 << 15)
            | (fn3 << 12)
            | (((imm >> 1) & 0xF) << 8)
            | (((imm >> 11) & 1) << 7)
            | 0x63
        )

    def enc_j(imm, dst):
        imm &= 0x1FFFFF
        return (
            (((imm >> 20) & 1) << 31)
            | (((imm >> 1) & 0x3FF) << 21)
            | (((imm >> 11) & 1) << 20)
            | (((imm >> 12) & 0xFF) << 12)
            | (dst << 7)
            | 0x6F
        )

    b = lambda hi, lo=None: ((c >> lo) & ((1 << (hi - lo + 1)) - 1)) if lo is not None else ((c >> hi) & 1)

    if op == 0:
        if f3 == 0:  # C.ADDI4SPN
            nzuimm = (b(10, 7) << 6) | (b(12, 11) << 4) | (b(5) << 3) | (b(6) << 2)
            return True, enc_i(nzuimm, 2, 0, rdp, 0x13)
        elif f3 == 2:  # C.LW
            uimm = (b(5) << 6) | (b(12, 10) << 3) | (b(6) << 2)
            return True, enc_i(uimm, rs1p, 2, rdp, 0x03)
        elif f3 == 3:  # C.LD
            uimm = (b(6, 5) << 6) | (b(12, 10) << 3)
            return True, enc_i(uimm, rs1p, 3, rdp, 0x03)
        elif f3 == 6:  # C.SW
            uimm = (b(5) << 6) | (b(12, 10) << 3) | (b(6) << 2)
            return True, enc_s(uimm, rs2p, rs1p, 2)
        elif f3 == 7:  # C.SD
            uimm = (b(6, 5) << 6) | (b(12, 10) << 3)
            return True, enc_s(uimm, rs2p, rs1p, 3)
    elif op == 1:
        imm6 = sext((b(12) << 5) | b(6, 2), 6)
        if f3 == 0:  # C.NOP / C.ADDI
            return True, enc_i(imm6, rd, 0, rd, 0x13)
        elif f3 == 1:  # C.ADDIW
            return True, enc_i(imm6, rd, 0, rd, 0x1B)
        elif f3 == 2:  # C.LI
            return True, enc_i(imm6, 0, 0, rd, 0x13)
        elif f3 == 3:
            if rd == 2:  # C.ADDI16SP
                imm16 = sext((b(12) << 9) | (b(4, 3) << 7) | (b(5) << 6) | (b(2) << 5) | (b(6) << 4), 10)
                return True, enc_i(imm16, 2, 0, 2, 0x13)
            else:  # C.LUI
                return True, ((imm6 & 0xFFFFF) << 12) | (rd << 7) | 0x37
        elif f3 == 4:
            sub = b(11, 10)
            shamt = (b(12) << 5) | b(6, 2)
            if sub == 0:  # C.SRLI
                return True, enc_i(shamt, rs1p, 5, rs1p, 0x13)
            elif sub == 1:  # C.SRAI
                return True, enc_i(0x400 | shamt, rs1p, 5, rs1p, 0x13)
            elif sub == 2:  # C.ANDI
                return True, enc_i(imm6, rs1p, 7, rs1p, 0x13)
            else:
                k = (b(12) << 2) | b(6, 5)
                tbl = {
                    0: (0x20, 0, 0x33),  # C.SUB
                    1: (0x00, 4, 0x33),  # C.XOR
                    2: (0x00, 6, 0x33),  # C.OR
                    3: (0x00, 7, 0x33),  # C.AND
                    4: (0x20, 0, 0x3B),  # C.SUBW
                    5: (0x00, 0, 0x3B),  # C.ADDW
                }
                fn7, fn3_r, opc_r = tbl[k]
                return True, enc_r(fn7, rs2p, rs1p, fn3_r, rs1p, opc_r)
        elif f3 == 5:  # C.J
            jimm = sext(
                (b(12) << 11) | (b(8) << 10) | (b(10, 9) << 8) | (b(6) << 7)
                | (b(7) << 6) | (b(2) << 5) | (b(11) << 4) | (b(5, 3) << 1),
                12,
            )
            return True, enc_j(jimm, 0)
        elif f3 in (6, 7):  # C.BEQZ / C.BNEZ
            bimm = sext(
                (b(12) << 8) | (b(6, 5) << 6) | (b(2) << 5) | (b(11, 10) << 3) | (b(4, 3) << 1),
                9,
            )
            return True, enc_b(bimm, 0, rs1p, 0 if f3 == 6 else 1)
    elif op == 2:
        if f3 == 0:  # C.SLLI
            shamt = (b(12) << 5) | b(6, 2)
            return True, enc_i(shamt, rd, 1, rd, 0x13)
        elif f3 == 2:  # C.LWSP
            uimm = (b(3, 2) << 6) | (b(12) << 5) | (b(6, 4) << 2)
            return True, enc_i(uimm, 2, 2, rd, 0x03)
        elif f3 == 3:  # C.LDSP
            uimm = (b(4, 2) << 6) | (b(12) << 5) | (b(6, 5) << 3)
            return True, enc_i(uimm, 2, 3, rd, 0x03)
        elif f3 == 4:
            if b(12) == 0:
                if rs2 == 0:
                    return True, enc_i(0, rs1, 0, 0, 0x67)  # C.JR
                else:
                    return True, enc_r(0, rs2, 0, 0, rd, 0x33)  # C.MV
            else:
                if rs1 == 0 and rs2 == 0:
                    return True, 0x00100073  # C.EBREAK
                elif rs2 == 0:
                    return True, enc_i(0, rs1, 0, 1, 0x67)  # C.JALR
                else:
                    return True, enc_r(0, rs2, rd, 0, rd, 0x33)  # C.ADD
        elif f3 == 6:  # C.SWSP
            uimm = (b(8, 7) << 6) | (b(12, 9) << 2)
            return True, enc_s(uimm, rs2, 2, 2)
        elif f3 == 7:  # C.SDSP
            uimm = (b(9, 7) << 6) | (b(12, 10) << 3)
            return True, enc_s(uimm, rs2, 2, 3)

    raise ValueError(f"Unsupported RVC encoding: 0x{c:04x}")


class Rv64GoldenModel:
    def __init__(
        self,
        imem: dict[int, int] | None = None,
        dmem: dict[int, int] | None = None,
        reset_pc: int = 0,
        imem_bytes: bytes | None = None,
    ):
        self.imem = imem or {}
        self.imem_bytes = imem_bytes
        self.dmem: dict[int, int] = dict(dmem or {})
        self.pc = reset_pc
        self.regs = [0] * 32
        self.csrs: dict[int, int] = {
            0x300: 0x0000_000A_0000_1800,  # mstatus
            0x301: 0x8000_0000_0094_1105,  # misa
            0x305: 0,                      # mtvec
            0x340: 0,                      # mscratch
            0x341: 0,                      # mepc
            0x342: 0,                      # mcause
            0x343: 0,                      # mtval
            0x180: 0,                      # satp
        }
        self.priv = 3  # M-mode
        self.lr_addr: int | None = None

    def _read_dw(self, addr: int) -> int:
        return self.dmem.get(addr & ~7, 0)

    def _write_dw(self, addr: int, wdata: int, wstrb: int):
        a = addr & ~7
        old = self.dmem.get(a, 0)
        nv = old
        for b in range(8):
            if (wstrb >> b) & 1:
                m = 0xFF << (8 * b)
                nv = (nv & ~m) | (wdata & m)
        self.dmem[a] = nv

    def _fetch32(self, pc: int) -> int:
        if self.imem_bytes is not None:
            if pc + 4 <= len(self.imem_bytes):
                return int.from_bytes(self.imem_bytes[pc:pc + 4], "little")
            elif pc + 2 <= len(self.imem_bytes):
                return int.from_bytes(self.imem_bytes[pc:pc + 2], "little")
            return 0x00000013
        return self.imem.get(pc, 0x00000013)

    def step(self) -> tuple[int, int, int, int, bool]:
        """Execute 1 RV64IMAC instruction. Returns (pc, expanded_insn, rd, wdata, wrote_rd)."""
        pc = self.pc
        raw = self._fetch32(pc)
        is_rvc, insn = expand_rvc(raw)
        step_len = 2 if is_rvc else 4
        op = insn & 0x7F
        rd = (insn >> 7) & 0x1F
        f3 = (insn >> 12) & 0x7
        rs1 = (insn >> 15) & 0x1F
        rs2 = (insn >> 20) & 0x1F
        f7 = (insn >> 25) & 0x7F

        v1 = self.regs[rs1]
        v2 = self.regs[rs2]

        imm_i = sext(insn >> 20, 12)
        imm_s = sext(((insn >> 25) << 5) | ((insn >> 7) & 0x1F), 12)
        imm_b = sext(
            (((insn >> 31) & 1) << 12)
            | (((insn >> 7) & 1) << 11)
            | (((insn >> 25) & 0x3F) << 5)
            | (((insn >> 8) & 0xF) << 1),
            13,
        )
        imm_u = sext(insn & 0xFFFFF000, 32)
        imm_j = sext(
            (((insn >> 31) & 1) << 20)
            | (((insn >> 12) & 0xFF) << 12)
            | (((insn >> 20) & 1) << 11)
            | (((insn >> 21) & 0x3FF) << 1),
            21,
        )

        next_pc = u64(pc + step_len)
        wdata = 0
        wrote_rd = False

        if op == 0x37:  # LUI
            wdata, wrote_rd = u64(imm_u), True
        elif op == 0x17:  # AUIPC
            wdata, wrote_rd = u64(pc + imm_u), True
        elif op == 0x6F:  # JAL
            wdata, wrote_rd = u64(pc + step_len), True
            next_pc = u64(pc + imm_j)
        elif op == 0x67:  # JALR
            wdata, wrote_rd = u64(pc + step_len), True
            next_pc = u64((v1 + imm_i) & ~1)
        elif op == 0x63:  # BRANCH
            taken = {
                0: v1 == v2,
                1: v1 != v2,
                4: s64(v1) < s64(v2),
                5: s64(v1) >= s64(v2),
                6: v1 < v2,
                7: v1 >= v2,
            }[f3]
            if taken:
                next_pc = u64(pc + imm_b)
        elif op == 0x03:  # LOAD
            addr = u64(v1 + imm_i)
            raw = self._read_dw(addr)
            off = addr & 7
            sh = raw >> (off * 8)
            wdata = {
                0: u64(sext(sh, 8)),
                1: u64(sext(sh, 16)),
                2: u64(sext(sh, 32)),
                3: raw,
                4: sh & 0xFF,
                5: sh & 0xFFFF,
                6: sh & 0xFFFFFFFF,
            }[f3]
            wrote_rd = True
        elif op == 0x23:  # STORE
            addr = u64(v1 + imm_s)
            off = addr & 7
            if f3 == 0:
                self._write_dw(addr, (v2 & 0xFF) << (off * 8), 1 << off)
            elif f3 == 1:
                self._write_dw(addr, (v2 & 0xFFFF) << ((off & ~1) * 8), 0x3 << (off & ~1))
            elif f3 == 2:
                self._write_dw(addr, (v2 & 0xFFFFFFFF) << ((off & ~3) * 8), 0xF << (off & ~3))
            elif f3 == 3:
                self._write_dw(addr, v2, 0xFF)
        elif op in (0x13, 0x1B):  # OP-IMM / OP-IMM-32
            is_w = (op == 0x1B)
            sh = (imm_i & 0x1F) if is_w else (imm_i & 0x3F)
            if f3 == 0:
                res = v1 + imm_i
            elif f3 == 2:
                res = 1 if s64(v1) < imm_i else 0
            elif f3 == 3:
                res = 1 if v1 < u64(imm_i) else 0
            elif f3 == 4:
                res = v1 ^ u64(imm_i)
            elif f3 == 6:
                res = v1 | u64(imm_i)
            elif f3 == 7:
                res = v1 & u64(imm_i)
            elif f3 == 1:
                res = ((v1 & MASK32) << sh) if is_w else (v1 << sh)
            elif f3 == 5:
                if (insn >> 30) & 1:
                    res = (s32(v1) >> sh) if is_w else (s64(v1) >> sh)
                else:
                    res = (u32(v1) >> sh) if is_w else (v1 >> sh)
            wdata = u64(s32(res)) if is_w else u64(res)
            wrote_rd = True
        elif op in (0x33, 0x3B):  # OP / OP-32 (I + M)
            is_w = (op == 0x3B)
            if f7 == 0x01:  # RV64M
                if f3 == 0:  # MUL / MULW
                    res = s64(v1) * s64(v2)
                elif f3 == 1:  # MULH
                    res = (s64(v1) * s64(v2)) >> 64
                elif f3 == 2:  # MULHSU
                    res = (s64(v1) * v2) >> 64
                elif f3 == 3:  # MULHU
                    res = (v1 * v2) >> 64
                elif f3 == 4:  # DIV / DIVW
                    a = s32(v1) if is_w else s64(v1)
                    b = s32(v2) if is_w else s64(v2)
                    mn = -(1 << 31) if is_w else -(1 << 63)
                    if b == 0:
                        res = -1
                    elif a == mn and b == -1:
                        res = a
                    else:
                        res = c_div_trunc(a, b)
                elif f3 == 5:  # DIVU / DIVUW
                    a = u32(v1) if is_w else v1
                    b = u32(v2) if is_w else v2
                    res = MASK64 if b == 0 else (a // b)
                elif f3 == 6:  # REM / REMW
                    a = s32(v1) if is_w else s64(v1)
                    b = s32(v2) if is_w else s64(v2)
                    mn = -(1 << 31) if is_w else -(1 << 63)
                    if b == 0:
                        res = a
                    elif a == mn and b == -1:
                        res = 0
                    else:
                        res = a - c_div_trunc(a, b) * b
                elif f3 == 7:  # REMU / REMUW
                    a = u32(v1) if is_w else v1
                    b = u32(v2) if is_w else v2
                    res = a if b == 0 else (a % b)
                wdata = u64(s32(res)) if is_w else u64(res)
                wrote_rd = True
            else:
                sh = (v2 & 0x1F) if is_w else (v2 & 0x3F)
                if f3 == 0:
                    res = (v1 - v2) if ((insn >> 30) & 1) else (v1 + v2)
                elif f3 == 1:
                    res = ((v1 & MASK32) << sh) if is_w else (v1 << sh)
                elif f3 == 2:
                    res = 1 if s64(v1) < s64(v2) else 0
                elif f3 == 3:
                    res = 1 if v1 < v2 else 0
                elif f3 == 4:
                    res = v1 ^ v2
                elif f3 == 5:
                    if (insn >> 30) & 1:
                        res = (s32(v1) >> sh) if is_w else (s64(v1) >> sh)
                    else:
                        res = (u32(v1) >> sh) if is_w else (v1 >> sh)
                elif f3 == 6:
                    res = v1 | v2
                elif f3 == 7:
                    res = v1 & v2
                wdata = u64(s32(res)) if is_w else u64(res)
                wrote_rd = True
        elif op == 0x2F:  # RV64A (AMO / LR / SC)
            amo_op = f7 >> 2
            addr = v1 & ~7
            if amo_op == 0b00010:  # LR.D
                self.lr_addr = addr
                wdata, wrote_rd = self._read_dw(addr), True
            elif amo_op == 0b00011:  # SC.D
                if self.lr_addr == addr:
                    self._write_dw(addr, v2, 0xFF)
                    wdata = 0
                else:
                    wdata = 1
                self.lr_addr = None
                wrote_rd = True
            else:
                old = self._read_dw(addr)
                nv = {
                    0b00001: v2,
                    0b00000: u64(old + v2),
                    0b00100: old ^ v2,
                    0b01100: old & v2,
                    0b01000: old | v2,
                    0b10000: old if s64(old) < s64(v2) else v2,
                    0b10100: old if s64(old) > s64(v2) else v2,
                }[amo_op]
                self._write_dw(addr, nv, 0xFF)
                wdata, wrote_rd = old, True
        elif op == 0x0F:  # FENCE
            pass
        elif op == 0x73:  # SYSTEM / CSR
            if f3 != 0:
                csr = (insn >> 20) & 0xFFF
                old = self.csrs.get(csr, 0)
                src = rs1 if (f3 & 4) else v1
                if (f3 & 3) == 1:
                    self.csrs[csr] = src
                elif (f3 & 3) == 2:
                    self.csrs[csr] = old | src
                elif (f3 & 3) == 3:
                    self.csrs[csr] = old & ~src
                wdata, wrote_rd = old, True
            else:
                imm12 = (insn >> 20) & 0xFFF
                if imm12 == 0x000:  # ECALL
                    self.csrs[0x341] = pc
                    self.csrs[0x342] = 11
                    next_pc = self.csrs[0x305] & ~3
                elif imm12 == 0x001:  # EBREAK
                    self.csrs[0x341] = pc
                    self.csrs[0x342] = 3
                    next_pc = self.csrs[0x305] & ~3
                elif imm12 == 0x302:  # MRET
                    next_pc = self.csrs[0x341]

        if wrote_rd and rd != 0:
            self.regs[rd] = u64(wdata)
        self.pc = next_pc
        return pc, insn, rd, (wdata if (wrote_rd and rd != 0) else 0), (wrote_rd and rd != 0)
