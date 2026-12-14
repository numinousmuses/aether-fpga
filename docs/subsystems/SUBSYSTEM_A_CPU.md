# Subsystem A: Aether-RV64 FPGA-Native RISC-V Processor

## Architectural Thesis
Conventional ASIC-oriented superscalar cores (e.g., Berkeley BOOM, XiangShan) map poorly to FPGA fabric because multi-ported flip-flop register files and deep CAM wakeup arrays consume 50,000–120,000+ LUTs and collapse post-route Fmax to 50–120 MHz. Conversely, scalar cores (e.g., FROST) achieve high Fmax but hit an IPC ceiling of ~0.85–0.95.

**Aether-RV64** targets the FPGA Pareto knee:
1. **LVT Banked Distributed-LUTRAM Register File (`aether_regfile.sv`)**: Implements 4R2W using two 1W banks (`bank0`/`bank1`) + a 32-bit flip-flop Live Value Table (`lvt_q`), eliminating 4×32:1 FF mux trees.
2. **Dual-Issue In-Order Scoreboard (`aether_cpu_top.sv`)**: Co-issues two independent instructions per 64-bit fetch beat (parameterized via `DUAL_ISSUE` for controlled DSE sweeps).
3. **BRAM/LUTRAM-Friendly Branch Predictor (`aether_bpu.sv`)**: GShare PHT + 64-entry BTB + 8-entry RAS.
4. **DSP-Mapped RV64M (`aether_muldiv.sv`)**: 2-cycle pipelined multiply + restoring divider handling full RISC-V spec corner cases (`div-by-0`, `INT64_MIN/-1`).
5. **Store-to-Load Forwarding & RV64A Atomics (`aether_lsu.sv`)**: Sub-word alignment, LR/SC reservation, full AMO RMW, and zero-stall 64-bit store-to-load forwarding.
6. **Custom `X_AETHER` ISA (`opcode = 0x0B`)**: Single-cycle hardware task submission (`aether.submit`), live completion polling (`aether.poll`), zero-polling hardware synchronization (`aether.wait`), and capability inspection (`aether.cap`).

## Files
- [aether_cpu_pkg.sv](../../rtl/cpu/aether_cpu_pkg.sv)
- [aether_bpu.sv](../../rtl/cpu/aether_bpu.sv)
- [aether_regfile.sv](../../rtl/cpu/aether_regfile.sv)
- [aether_alu.sv](../../rtl/cpu/aether_alu.sv)
- [aether_muldiv.sv](../../rtl/cpu/aether_muldiv.sv)
- [aether_lsu.sv](../../rtl/cpu/aether_lsu.sv)
- [aether_csr.sv](../../rtl/cpu/aether_csr.sv)
- [aether_cpu_top.sv](../../rtl/cpu/aether_cpu_top.sv)
