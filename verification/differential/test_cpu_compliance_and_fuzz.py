"""
Subsystem A (Aether-RV64) Architectural Compliance, 5,000-Instruction Differential
Fuzzing, and Real Rust-Compiled RV64 Binary Verification.
Evidence Level 3: Commit-by-Commit Differential Verification against Rv64GoldenModel.
"""
import pathlib
import random
import subprocess
import sys
import tempfile
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly, Timer

ROOT = pathlib.Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from verification.sim_utils import run_verilator_test, save_sim_result
from verification.differential.rv64_golden import Rv64GoldenModel, MASK64
from verification.differential.rv64_asm import (
    enc_r, enc_i, enc_s, enc_b, enc_u, enc_j,
    ADDI, XORI, ORI, ANDI, SLLI, SRLI, ADD, SUB, XOR, OR, AND, SLT,
    MUL, DIV, REM, ADDW, LUI, LD, LW, SD, SW, BEQ, BNE, BLT, JAL, JALR,
    AMOADD_D, CSRRW, CSRRS, ECALL, MRET, NOP,
)

# Extra RV64IMA encoders for exhaustive architectural compliance
SLTI   = lambda rd, rs1, imm: enc_i(0x13, rd, 2, rs1, imm)
SLTIU  = lambda rd, rs1, imm: enc_i(0x13, rd, 3, rs1, imm)
SRAI   = lambda rd, rs1, sh:  enc_i(0x13, rd, 5, rs1, 0x400 | (sh & 0x3F))
ADDIW  = lambda rd, rs1, imm: enc_i(0x1B, rd, 0, rs1, imm)
SLLIW  = lambda rd, rs1, sh:  enc_i(0x1B, rd, 1, rs1, sh & 0x1F)
SRLIW  = lambda rd, rs1, sh:  enc_i(0x1B, rd, 5, rs1, sh & 0x1F)
SRAIW  = lambda rd, rs1, sh:  enc_i(0x1B, rd, 5, rs1, 0x400 | (sh & 0x1F))
SLL    = lambda rd, rs1, rs2: enc_r(0x33, rd, 1, rs1, rs2, 0x00)
SLTU   = lambda rd, rs1, rs2: enc_r(0x33, rd, 3, rs1, rs2, 0x00)
SRL    = lambda rd, rs1, rs2: enc_r(0x33, rd, 5, rs1, rs2, 0x00)
SRA    = lambda rd, rs1, rs2: enc_r(0x33, rd, 5, rs1, rs2, 0x20)
SUBW   = lambda rd, rs1, rs2: enc_r(0x3B, rd, 0, rs1, rs2, 0x20)
SLLW   = lambda rd, rs1, rs2: enc_r(0x3B, rd, 1, rs1, rs2, 0x00)
SRLW   = lambda rd, rs1, rs2: enc_r(0x3B, rd, 5, rs1, rs2, 0x00)
SRAW   = lambda rd, rs1, rs2: enc_r(0x3B, rd, 5, rs1, rs2, 0x20)
MULH   = lambda rd, rs1, rs2: enc_r(0x33, rd, 1, rs1, rs2, 0x01)
MULHSU = lambda rd, rs1, rs2: enc_r(0x33, rd, 2, rs1, rs2, 0x01)
MULHU  = lambda rd, rs1, rs2: enc_r(0x33, rd, 3, rs1, rs2, 0x01)
DIVU   = lambda rd, rs1, rs2: enc_r(0x33, rd, 5, rs1, rs2, 0x01)
REMU   = lambda rd, rs1, rs2: enc_r(0x33, rd, 7, rs1, rs2, 0x01)
MULW   = lambda rd, rs1, rs2: enc_r(0x3B, rd, 0, rs1, rs2, 0x01)
DIVW   = lambda rd, rs1, rs2: enc_r(0x3B, rd, 4, rs1, rs2, 0x01)
DIVUW  = lambda rd, rs1, rs2: enc_r(0x3B, rd, 5, rs1, rs2, 0x01)
REMW   = lambda rd, rs1, rs2: enc_r(0x3B, rd, 6, rs1, rs2, 0x01)
REMUW  = lambda rd, rs1, rs2: enc_r(0x3B, rd, 7, rs1, rs2, 0x01)
AUIPC  = lambda rd, imm20:    enc_u(0x17, rd, imm20)
LB     = lambda rd, rs1, imm: enc_i(0x03, rd, 0, rs1, imm)
LH     = lambda rd, rs1, imm: enc_i(0x03, rd, 1, rs1, imm)
LBU    = lambda rd, rs1, imm: enc_i(0x03, rd, 4, rs1, imm)
LHU    = lambda rd, rs1, imm: enc_i(0x03, rd, 5, rs1, imm)
LWU    = lambda rd, rs1, imm: enc_i(0x03, rd, 6, rs1, imm)
SB     = lambda rs2, rs1, imm: enc_s(0x23, 0, rs1, rs2, imm)
SH     = lambda rs2, rs1, imm: enc_s(0x23, 1, rs1, rs2, imm)
BGE    = lambda rs1, rs2, imm: enc_b(0x63, 5, rs1, rs2, imm)
BLTU   = lambda rs1, rs2, imm: enc_b(0x63, 6, rs1, rs2, imm)
BGEU   = lambda rs1, rs2, imm: enc_b(0x63, 7, rs1, rs2, imm)
LR_D      = lambda rd, rs1:      enc_r(0x2F, rd, 3, rs1, 0,   0x08)
SC_D      = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x0C)
AMOSWAP_D = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x04)
AMOXOR_D  = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x10)
AMOAND_D  = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x30)
AMOOR_D   = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x20)
AMOMIN_D  = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x40)
AMOMAX_D  = lambda rd, rs1, rs2: enc_r(0x2F, rd, 3, rs1, rs2, 0x50)


async def run_differential(
    dut,
    imem: dict[int, int] | None,
    stop_pc: int,
    max_cycles: int = 20000,
    imem_bytes: bytes | None = None,
):
    """Run RTL and Rv64GoldenModel lockstep commit-by-commit, verifying EVERY commit."""
    cocotb.start_soon(Clock(dut.clk, 2.5, unit="ns").start())
    golden = Rv64GoldenModel(imem=imem, imem_bytes=imem_bytes)
    dmem = {}

    dut.rst_n.value = 0
    dut.pd_id_i.value = 0
    dut.if_resp_valid_i.value = 0
    dut.if_resp_data_i.value = 0
    dut.dmem_req_ready_i.value = 1
    dut.dmem_resp_valid_i.value = 0
    dut.dmem_resp_i.value = 0
    dut.sched_sub_ready_i.value = 1
    dut.sched_sub_alloc_id_i.value = 0
    dut.sched_done_bitmap_i.value = 0
    dut.sched_done_valid_i.value = 0
    dut.sched_done_i.value = 0
    dut.hyp_cap_mask_i.value = 0xFF

    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1

    pending_mem = None
    total_commits = 0
    dual_commits = 0
    cycles = 0

    while cycles < max_cycles:
        await Timer(1, unit="ps")
        pc_al = int(dut.if_req_pc_o.value) & ~7
        if imem_bytes is not None:
            chunk = bytearray(8)
            for bi in range(8):
                if pc_al + bi < len(imem_bytes):
                    chunk[bi] = imem_bytes[pc_al + bi]
            dut.if_resp_valid_i.value = 1
            dut.if_resp_data_i.value = int.from_bytes(chunk, "little")
        else:
            w0 = imem.get(pc_al, NOP())
            w1 = imem.get(pc_al + 4, NOP())
            dut.if_resp_valid_i.value = 1
            dut.if_resp_data_i.value = (w1 << 32) | w0

        if pending_mem is not None:
            src_id, rdata = pending_mem
            dut.dmem_resp_valid_i.value = 1
            dut.dmem_resp_i.value = (src_id << 68) | (rdata & MASK64)
            pending_mem = None
        else:
            dut.dmem_resp_valid_i.value = 0

        await ReadOnly()

        c0 = int(dut.commit0_valid_o.value)
        c1 = int(dut.commit1_valid_o.value)

        # Handle trap-only cycles (ECALL/EBREAK jump to mtvec without setting commit0_valid_o)
        cur_pc = int(dut.pc_o.value)
        if not c0 and imem is not None and imem.get(cur_pc, 0) in (0x00000073, 0x00100073) and cur_pc == golden.pc:
            golden.step()

        if c0:
            rtl_pc = int(dut.commit0_pc_o.value)
            rtl_rd = int(dut.commit0_rd_o.value)
            rtl_wd = int(dut.commit0_wdata_o.value)
            g_pc, g_insn, g_rd, g_wd, g_we = golden.step()
            assert rtl_pc == g_pc, f"Slot0 PC mismatch at commit {total_commits}: RTL={rtl_pc:#x} GOLDEN={g_pc:#x}"
            if g_we:
                assert rtl_rd == g_rd and rtl_wd == g_wd, (
                    f"Slot0 DATA mismatch at PC={g_pc:#x} insn={g_insn:#010x}: "
                    f"RTL(x{rtl_rd}={rtl_wd:#x}) != GOLDEN(x{g_rd}={g_wd:#x})"
                )
            total_commits += 1

        if c1:
            dual_commits += 1
            rtl_pc = int(dut.commit1_pc_o.value)
            rtl_rd = int(dut.commit1_rd_o.value)
            rtl_wd = int(dut.commit1_wdata_o.value)
            g_pc, g_insn, g_rd, g_wd, g_we = golden.step()
            assert rtl_pc == g_pc, f"Slot1 PC mismatch at commit {total_commits}: RTL={rtl_pc:#x} GOLDEN={g_pc:#x}"
            if g_we:
                assert rtl_rd == g_rd and rtl_wd == g_wd, (
                    f"Slot1 DATA mismatch at PC={g_pc:#x} insn={g_insn:#010x}: "
                    f"RTL(x{rtl_rd}={rtl_wd:#x}) != GOLDEN(x{g_rd}={g_wd:#x})"
                )
            total_commits += 1

        if int(dut.dmem_req_valid_o.value) == 1:
            req = int(dut.dmem_req_o.value)
            wstrb = req & 0xFF
            wdata = (req >> 8) & MASK64
            addr = (req >> 72) & ((1 << 40) - 1)
            op = (req >> 113) & 0x3
            src_id = (req >> 136) & 0xF
            old = dmem.get(addr, 0)
            if op == 1:
                nv = old
                for b in range(8):
                    if (wstrb >> b) & 1:
                        m = 0xFF << (8 * b)
                        nv = (nv & ~m) | (wdata & m)
                dmem[addr] = nv
                pending_mem = (src_id, 0)
            else:
                pending_mem = (src_id, old)

        await RisingEdge(dut.clk)
        cycles += 1
        if cur_pc == stop_pc:
            break

    # Verify final memory contents match golden model byte-for-byte!
    for addr, gval in golden.dmem.items():
        assert dmem.get(addr, 0) == gval, f"DMEM mismatch at {addr:#x}: RTL={dmem.get(addr, 0):#x} != GOLDEN={gval:#x}"

    return total_commits, dual_commits, cycles, golden


@cocotb.test()
async def cocotb_test_rv64ima_architectural_compliance(dut):
    """Exhaustive RV64I + RV64M + RV64A + Sub-word Load/Store + Trap compliance suite."""
    prog = [
        # Test LUI, AUIPC, negative immediates, x0 immutability
        ADDI(0, 0, 123),             # x0 must remain 0!
        LUI(1, 0x80000),             # x1 = 0xFFFF_FFFF_8000_0000 (sign-ext!)
        SLLI(2, 1, 32),              # x2 = 0x8000_0000_0000_0000 (INT64_MIN)
        ADDI(3, 0, -1),              # x3 = -1
        AUIPC(4, 1),                 # x4 = PC + 0x1000
        # Test shifts & *W 32-bit sign extensions
        SRLI(5, 2, 63),              # 1
        SRAI(6, 2, 63),              # -1
        ADDIW(7, 1, 0),              # sign-ext 32-bit
        SLLIW(8, 3, 16),
        SRLIW(9, 8, 8),
        SRAIW(10, 8, 8),
        ADDW(11, 7, 8),
        SUBW(12, 7, 9),
        SLLW(13, 11, 5),
        SRLW(14, 11, 5),
        SRAW(15, 11, 5),
        SLTI(16, 2, 0),              # 1
        SLTIU(17, 2, 1),             # 0
        SLTU(18, 5, 2),              # 1
        # Test full RV64M including MULH/MULHSU/MULHU, INT64_MIN/-1, div-by-0, *W
        ADDI(19, 0, -37),
        ADDI(20, 0, 7),
        MUL(21, 19, 20),
        MULH(22, 19, 20),
        MULHSU(23, 19, 20),
        MULHU(24, 3, 3),
        DIV(25, 2, 3),               # INT64_MIN / -1 == INT64_MIN
        REM(26, 2, 3),               # INT64_MIN % -1 == 0
        DIVU(27, 2, 20),
        REMU(28, 2, 20),
        MULW(21, 19, 20),
        DIVW(22, 1, 3),              # INT32_MIN / -1 == INT32_MIN
        REMW(23, 1, 3),              # 0
        DIVUW(24, 3, 20),
        REMUW(25, 3, 20),
        # Test all sub-word stores & signed/unsigned loads across offsets
        ADDI(29, 0, 0x200),
        SD(2, 29, 0),
        SB(19, 29, 1),               # byte offset 1
        SH(20, 29, 2),               # halfword offset 2
        SW(1, 29, 4),                # word offset 4
        LB(11, 29, 1),
        LBU(12, 29, 1),
        LH(13, 29, 2),
        LHU(14, 29, 2),
        LW(15, 29, 4),
        LWU(16, 29, 4),
        LD(17, 29, 0),
        # Test RV64A: LR.D / SC.D (succeed & fail) + all 7 AMO ops
        LR_D(18, 29),
        SC_D(19, 29, 20),            # succeeds -> rd=0, mem[0x200]=7
        SC_D(20, 29, 19),            # reservation cleared -> fails rd=1!
        AMOSWAP_D(21, 29, 28),
        AMOADD_D(22, 29, 5),
        AMOXOR_D(23, 29, 3),
        AMOAND_D(24, 29, 28),
        AMOOR_D(25, 29, 1),
        AMOMIN_D(26, 29, 2),
        AMOMAX_D(27, 29, 5),
        # Test Trap & MRET: set mtvec to trap_handler at end, ECALL -> handler adds 4 to mepc -> MRET
        ADDI(30, 0, 0x100),          # trap handler at 0x100
        CSRRW(0, 0x305, 30),         # mtvec = 0x100
        ECALL(),                     # jumps to 0x100 -> returns to next insn!
        ADDI(31, 0, 0x777),          # verifies return from MRET!
        JAL(0, 0),                   # halt
    ]
    imem = {i * 4: insn for i, insn in enumerate(prog)}
    stop_pc = (len(prog) - 1) * 4
    # Trap handler at 0x100: mepc += 4; mret
    imem[0x100] = CSRRS(28, 0x341, 0)
    imem[0x104] = ADDI(28, 28, 4)
    imem[0x108] = CSRRW(0, 0x341, 28)
    imem[0x10C] = MRET()

    commits, duals, cycles, golden = await run_differential(dut, imem, stop_pc=stop_pc, max_cycles=2000)
    assert golden.regs[31] == 0x777, "ECALL/MRET did not resume properly!"
    save_sim_result("cpu_rv64ima_compliance", {
        "status": "PASS",
        "commits_verified_bit_exact": commits,
        "dual_issue_cycles": duals,
        "cycles": cycles,
        "extensions_verified": ["RV64I", "RV64M", "RV64A", "Zicsr", "M-mode-Traps"],
    })


@cocotb.test()
async def cocotb_test_rv64_5000_insn_differential_fuzz(dut):
    """Constrained-random 5,000-instruction differential fuzz test (RTL vs Golden Model)."""
    rng = random.Random(20261214)
    prog = []
    # Seed registers x1..x15 with interesting corner-case constants (negative, max, powers of 2)
    seeds = [0, 1, -1, 7, -13, 0x7FF, -0x800, 42, 255, -256, 1024, 0x555, -0x555, 17, 31]
    for r, val in enumerate(seeds, start=1):
        prog.append(ADDI(r, 0, val))
    # Base memory pointer in x30 = 0x1000
    prog.append(ADDI(30, 0, 0x400))

    # Generate 5,020 randomized RV64I + RV64M + Load/Store + Forward-Branch instructions
    n_fuzz = 5020
    for idx in range(n_fuzz):
        choice = rng.random()
        rd = rng.randint(0, 28)
        rs1 = rng.randint(0, 28)
        rs2 = rng.randint(0, 28)
        if choice < 0.35:
            # ALU R-type (64b & 32b *W)
            op_fn = rng.choice([ADD, SUB, XOR, OR, AND, SLT, SLTU, SLL, SRL, SRA, ADDW, SUBW, SLLW, SRLW, SRAW])
            prog.append(op_fn(rd, rs1, rs2))
        elif choice < 0.65:
            # ALU I-type (64b & 32b *W)
            imm = rng.randint(-1024, 1023)
            op_fn = rng.choice([ADDI, XORI, ORI, ANDI, SLTI, SLTIU, ADDIW])
            prog.append(op_fn(rd, rs1, imm))
        elif choice < 0.78:
            # Shift-imm / LUI
            sh = rng.randint(0, 31)
            op_fn = rng.choice([SLLI, SRLI, SRAI, SLLIW, SRLIW, SRAIW])
            prog.append(op_fn(rd, rs1, sh))
        elif choice < 0.85:
            # RV64M Multiply (fast 2-cyc DSP ops; occasional DIV/REM)
            if rng.random() < 0.85:
                op_fn = rng.choice([MUL, MULH, MULHSU, MULHU, MULW])
            else:
                op_fn = rng.choice([DIV, DIVU, REM, REMU, DIVW, REMW])
            prog.append(op_fn(rd, rs1, rs2))
        elif choice < 0.94:
            # Safe aligned 64-bit / 32-bit Load & Store inside scratchpad [0x400..0x478]
            off = rng.randrange(0, 128, 8)
            if rng.random() < 0.5:
                prog.append(SD(rs2, 30, off))
            else:
                prog.append(rng.choice([LD, LW, LWU, LH, LB])(rd, 30, off))
        else:
            # Forward conditional branch (+8 bytes -> skips 1 insn when taken, never loops!)
            if idx < n_fuzz - 4:
                br_fn = rng.choice([BEQ, BNE, BLT, BGE, BLTU, BGEU])
                prog.append(br_fn(rs1, rs2, 8))
            else:
                prog.append(ADDI(rd, rs1, 1))

    stop_pc = len(prog) * 4
    prog.append(JAL(0, 0))
    imem = {i * 4: insn for i, insn in enumerate(prog)}

    commits, duals, cycles, _ = await run_differential(dut, imem, stop_pc=stop_pc, max_cycles=30000)
    assert commits >= 4800, f"Expected >= 4800 differential commits, got {commits}"
    save_sim_result("cpu_5000_insn_diff_fuzz", {
        "status": "PASS",
        "instructions_committed_and_checked": commits,
        "dual_issue_cycles": duals,
        "cycles": cycles,
        "measured_random_ipc": round(commits / max(1, cycles), 3),
        "mismatches": 0,
    })


@cocotb.test()
async def cocotb_test_real_rust_compiled_rv64_binary(dut):
    """
    Compile a real #![no_std] Rust RV64IMA program (Fibonacci + multiplicative checksum
    with volatile/black_box barriers so LLVM emits real loops, branches, ALU, and MUL
    instructions instead of constant-folding) using `rustc --target riscv64imac-unknown-none-elf`,
    extract the ELF .text.entry instructions, and verify EVERY commit bit-exact on Aether-RV64!
    """
    rust_src = r"""
#![no_std]
#![no_main]
use core::panic::PanicInfo;

#[panic_handler]
fn panic(_: &PanicInfo) -> ! { loop {} }

#[no_mangle]
#[link_section = ".text.entry"]
pub extern "C" fn _start() -> ! {
    // Seed N via inline asm so LLVM cannot constant-fold the loop away
    let n: u64;
    unsafe {
        core::arch::asm!(
            ".option norvc",
            "addi {n}, zero, 12",
            n = out(reg) n,
            options(nomem, nostack)
        );
    }
    let mut a: u64 = 0;
    let mut b: u64 = 1;
    let mut acc: u64 = 1;
    let mut i: u64 = 0;
    while i < n {
        let next = a.wrapping_add(b);
        a = b;
        b = next;
        acc = acc.wrapping_mul(3).wrapping_add(a);
        i = i.wrapping_add(1);
    }
    // Place fib(12)=144 in a0 (x10) and checksum in a1 (x11), then halt on 32-bit JAL x0, 0
    unsafe {
        core::arch::asm!(
            ".option norvc",
            "1: jal zero, 1b",
            in("a0") a,
            in("a1") acc,
            options(noreturn)
        );
    }
}
"""
    with tempfile.TemporaryDirectory() as td:
        src_p = pathlib.Path(td) / "fib.rs"
        obj_p = pathlib.Path(td) / "fib.o"
        src_p.write_text(rust_src)
        # Compile strictly to 32-bit RV64IMA (-C target-feature=-c,-zca disables both C and Zca)
        subprocess.run(
            [
                "rustc",
                "--target", "riscv64imac-unknown-none-elf",
                "-C", "target-feature=-c,-zca",
                "-C", "opt-level=2",
                "--emit=obj",
                "-o", str(obj_p),
                str(src_p),
            ],
            check=True,
        )
        # Parse ELF64 section header table cleanly in pure Python to extract .text.entry bytes!
        raw = obj_p.read_bytes()
        import struct
        e_shoff = struct.unpack_from("<Q", raw, 40)[0]
        e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", raw, 58)
        shstr_off = struct.unpack_from("<Q", raw, e_shoff + e_shstrndx * e_shentsize + 24)[0]

        text_bytes = None
        for idx in range(e_shnum):
            sh_base = e_shoff + idx * e_shentsize
            sh_name_off = struct.unpack_from("<I", raw, sh_base)[0]
            sh_offset, sh_size = struct.unpack_from("<QQ", raw, sh_base + 24)
            end = raw.index(b"\x00", shstr_off + sh_name_off)
            name = raw[shstr_off + sh_name_off:end].decode("ascii", errors="ignore")
            if name == ".text.entry":
                text_bytes = raw[sh_offset:sh_offset + sh_size]
                break
        assert text_bytes is not None and len(text_bytes) >= 16 and len(text_bytes) % 4 == 0, (
            f"Unexpected .text.entry size={None if text_bytes is None else len(text_bytes)}"
        )

    insns = [int.from_bytes(text_bytes[i:i + 4], "little") for i in range(0, len(text_bytes), 4)]
    imem = {i * 4: w for i, w in enumerate(insns)}
    stop_pc = next(i * 4 for i, w in enumerate(insns) if w == 0x0000006F)

    commits, duals, cycles, golden = await run_differential(dut, imem, stop_pc=stop_pc, max_cycles=1000)
    # Compute expected checksum in Python
    a_exp, b_exp, acc_exp = 0, 1, 1
    for _ in range(12):
        a_exp, b_exp = b_exp, (a_exp + b_exp) & 0xFFFFFFFFFFFFFFFF
        acc_exp = (acc_exp * 3 + a_exp) & 0xFFFFFFFFFFFFFFFF
    assert golden.regs[10] == 144, f"Rust RV64 fib(12) wrong: a0={golden.regs[10]} != 144"
    assert golden.regs[11] == acc_exp, f"Rust RV64 checksum wrong: a1={golden.regs[11]} != {acc_exp}"
    save_sim_result("cpu_real_rust_rv64_binary", {
        "status": "PASS",
        "compiler": "rustc riscv64imac-unknown-none-elf (-C target-feature=-c,-zca -C opt-level=2)",
        "binary_insns": len(insns),
        "commits_verified_bit_exact": commits,
        "dual_issue_cycles": duals,
        "cycles": cycles,
        "fib_12_a0_verified": golden.regs[10],
        "checksum_a1_verified": golden.regs[11],
    })


CPU_SOURCES = [
    "rtl/common/aether_pkg.sv",
    "rtl/cpu/aether_cpu_pkg.sv",
    "rtl/cpu/aether_bpu.sv",
    "rtl/cpu/aether_regfile.sv",
    "rtl/cpu/aether_alu.sv",
    "rtl/cpu/aether_muldiv.sv",
    "rtl/cpu/aether_lsu.sv",
    "rtl/cpu/aether_csr.sv",
    "rtl/cpu/aether_rvc_decoder.sv",
    "rtl/cpu/aether_cpu_top.sv",
]


@cocotb.test()
async def cocotb_test_rv64imac_compressed_coremark_style_bench(dut):
    """
    Compile a real #![no_std] Rust CoreMark-inspired workload (CRC-16 + 4-state FSM +
    4x4 Matrix MAC) with NATIVE 16-bit compressed RV64IMAC (`rustc --target
    riscv64imac-unknown-none-elf -C opt-level=2`, C/Zca ENABLED!), measure exact RVC
    code-size compression vs uncompressed RV64IMA, and verify EVERY commit bit-exact
    on Aether-RV64's mixed-width dual-issue pipeline!
    """
    rust_bench = r"""
#![no_std]
#![no_main]
use core::panic::PanicInfo;

#[panic_handler]
fn panic(_: &PanicInfo) -> ! { loop {} }

#[no_mangle]
#[link_section = ".text.entry"]
pub extern "C" fn _start() -> ! {
    // Seed iteration count & initial stack pointer via asm so LLVM emits real loops
    let iters: u64;
    unsafe {
        core::arch::asm!(
            "addi sp, zero, 0x700",
            "addi {n}, zero, 4",
            n = out(reg) iters,
            options(nomem)
        );
    }

    // Derive CRC-16 poly 0xA001 from runtime `iters` (4) so LLVM executes the
    // real bit-by-bit CRC loop rather than synthesizing a .rodata lookup table.
    let poly: u64 = (iters << 13) | (iters << 11) | 1;
    let mut crc: u64 = 0xFFFF;
    let mut state: u64 = 0;
    let mut mat_acc: u64 = 0;
    let mut it: u64 = 0;

    while it < iters {
        // 1. CoreMark Pillar 1: Bit-level CRC-16 (poly 0xA001)
        let mut data: u64 = (it.wrapping_mul(37).wrapping_add(0x5A)) & 0xFFFF;
        let mut bit: u64 = 0;
        while bit < 8 {
            let x = (crc ^ data) & 1;
            crc >>= 1;
            if x != 0 {
                crc ^= poly;
            }
            data >>= 1;
            bit += 1;
        }

        // 2. CoreMark Pillar 2: 4-state FSM transition engine
        let mut s: u64 = 0;
        while s < 12 {
            let tok = (crc.wrapping_add(s).wrapping_add(it)) & 3;
            if state == 0 {
                state = if tok == 0 { 1 } else { 2 };
            } else if state == 1 {
                state = if tok < 2 { 3 } else { 0 };
            } else if state == 2 {
                state = if tok == 3 { 1 } else { 3 };
            } else {
                state = if tok == 0 { 0 } else { 2 };
            }
            mat_acc = mat_acc.wrapping_add(state.wrapping_mul(s.wrapping_add(1)));
            s += 1;
        }

        // 3. CoreMark Pillar 3: 4x4 Integer Matrix Multiply-Accumulate
        let mut r: u64 = 0;
        while r < 4 {
            let mut c: u64 = 0;
            while c < 4 {
                let mut k: u64 = 0;
                let mut sum: u64 = 0;
                while k < 4 {
                    let a_val = (r.wrapping_mul(4).wrapping_add(k).wrapping_add(it)) & 15;
                    let b_val = (k.wrapping_mul(4).wrapping_add(c).wrapping_add(1)) & 15;
                    sum = sum.wrapping_add(a_val.wrapping_mul(b_val));
                    k += 1;
                }
                mat_acc = mat_acc.wrapping_add(sum);
                c += 1;
            }
            r += 1;
        }
        it += 1;
    }

    let final_hash = (crc << 32) ^ mat_acc ^ state;
    unsafe {
        core::arch::asm!(
            ".option norvc",
            "1: jal zero, 1b",
            in("a0") final_hash,
            in("a1") crc,
            options(noreturn)
        );
    }
}
"""
    import struct

    def extract_text(obj_path: pathlib.Path) -> bytes:
        raw = obj_path.read_bytes()
        e_shoff = struct.unpack_from("<Q", raw, 40)[0]
        e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", raw, 58)
        shstr_off = struct.unpack_from("<Q", raw, e_shoff + e_shstrndx * e_shentsize + 24)[0]
        for idx in range(e_shnum):
            sh_base = e_shoff + idx * e_shentsize
            sh_name_off = struct.unpack_from("<I", raw, sh_base)[0]
            sh_offset, sh_size = struct.unpack_from("<QQ", raw, sh_base + 24)
            end = raw.index(b"\x00", shstr_off + sh_name_off)
            name = raw[shstr_off + sh_name_off:end].decode("ascii", errors="ignore")
            if name == ".text.entry":
                return raw[sh_offset:sh_offset + sh_size]
        raise AssertionError(".text.entry not found")

    with tempfile.TemporaryDirectory() as td:
        src_p = pathlib.Path(td) / "bench.rs"
        obj_rvc = pathlib.Path(td) / "bench_rvc.o"
        obj_32 = pathlib.Path(td) / "bench_32.o"
        src_p.write_text(rust_bench)
        # 1. Compile NATIVE RV64IMAC (16-bit compressed instructions ENABLED!)
        subprocess.run(
            ["rustc", "--target", "riscv64imac-unknown-none-elf", "-C", "opt-level=2", "--emit=obj", "-o", str(obj_rvc), str(src_p)],
            check=True,
        )
        # 2. Compile uncompressed RV64IMA strictly to measure exact RVC code-size savings
        subprocess.run(
            ["rustc", "--target", "riscv64imac-unknown-none-elf", "-C", "target-feature=-c,-zca", "-C", "opt-level=2", "--emit=obj", "-o", str(obj_32), str(src_p)],
            check=True,
        )
        rvc_bytes = extract_text(obj_rvc)
        uncomp_bytes = extract_text(obj_32)

    # Count 16-bit RVC vs 32-bit instructions in the compiled binary & find halt `0x0000006f`
    pos = 0
    rvc_cnt = 0
    rv32_cnt = 0
    stop_pc = None
    while pos + 2 <= len(rvc_bytes):
        hw = int.from_bytes(rvc_bytes[pos:pos + 2], "little")
        if (hw & 0x3) != 0x3:
            rvc_cnt += 1
            pos += 2
        else:
            w = int.from_bytes(rvc_bytes[pos:pos + 4], "little")
            if w == 0x0000006F:
                stop_pc = pos
            rv32_cnt += 1
            pos += 4
    assert rvc_cnt >= 15, f"Expected real RVC compressed instructions, got only {rvc_cnt}"
    assert stop_pc is not None, "Could not locate halt JAL x0,0 in compressed ELF!"

    commits, duals, cycles, golden = await run_differential(
        dut, imem=None, stop_pc=stop_pc, max_cycles=15000, imem_bytes=rvc_bytes
    )

    # Independent Python reference for CRC-16 + FSM + 4x4 Matrix MAC
    crc, state, mat_acc = 0xFFFF, 0, 0
    for it in range(4):
        data = (it * 37 + 0x5A) & 0xFFFF
        for _ in range(8):
            x = (crc ^ data) & 1
            crc >>= 1
            if x:
                crc ^= 0xA001
            data >>= 1
        for s in range(12):
            tok = (crc + s + it) & 3
            if state == 0:
                state = 1 if tok == 0 else 2
            elif state == 1:
                state = 3 if tok < 2 else 0
            elif state == 2:
                state = 1 if tok == 3 else 3
            else:
                state = 0 if tok == 0 else 2
            mat_acc = (mat_acc + state * (s + 1)) & MASK64
        for r in range(4):
            for c in range(4):
                sm = 0
                for k in range(4):
                    sm += ((r * 4 + k + it) & 15) * ((k * 4 + c + 1) & 15)
                mat_acc = (mat_acc + sm) & MASK64
    exp_hash = ((crc << 32) ^ mat_acc ^ state) & MASK64
    assert golden.regs[10] == exp_hash, f"RV64IMAC bench hash mismatch: {golden.regs[10]:#x} != {exp_hash:#x}"
    assert golden.regs[11] == crc, f"RV64IMAC bench CRC mismatch: {golden.regs[11]:#x} != {crc:#x}"

    code_size_reduction_pct = round(100.0 * (1.0 - len(rvc_bytes) / max(1, len(uncomp_bytes))), 2)
    ipc = round(commits / max(1, cycles), 3)
    save_sim_result("cpu_rv64imac_rvc_benchmark", {
        "status": "PASS",
        "compiler": "rustc riscv64imac-unknown-none-elf (-C opt-level=2, native C/Zca enabled)",
        "workload": "CoreMark-style Rust kernel (CRC-16 + 4-state FSM + 4x4 Matrix MAC, 4 iters; NOT official EEMBC certified CoreMark)",
        "binary_bytes_rv64imac": len(rvc_bytes),
        "binary_bytes_rv64ima_uncompressed": len(uncomp_bytes),
        "rvc_code_size_reduction_pct": code_size_reduction_pct,
        "static_rvc_16b_insns": rvc_cnt,
        "static_rv32_32b_insns": rv32_cnt,
        "commits_verified_bit_exact": commits,
        "dual_issue_cycles": duals,
        "cycles": cycles,
        "measured_ipc": ipc,
        "mismatches": 0,
        "verified_crc16": hex(crc),
        "verified_hash_a0": hex(exp_hash),
    })


def test_cpu_compliance_fuzz_and_rust_binary():
    for tf in [
        "cocotb_test_rv64ima_architectural_compliance",
        "cocotb_test_rv64_5000_insn_differential_fuzz",
        "cocotb_test_real_rust_compiled_rv64_binary",
        "cocotb_test_rv64imac_compressed_coremark_style_bench",
    ]:
        run_verilator_test(
            top="aether_cpu_top",
            sources=CPU_SOURCES,
            test_module="verification.differential.test_cpu_compliance_and_fuzz",
            build_name="unit_cpu_dual",
            parameters={"DUAL_ISSUE": 1},
            test_filter=tf,
        )
