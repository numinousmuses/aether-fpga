# Project Status (`STATUS.md`)

**Last Updated**: 2026-12-14  
**Repository**: `https://github.com/numinousmuses/fpga-platform` (private)  
**Overall Status**: **Phases 1–4 Complete & Verified (L1/L3/L4 + 6/6 Formal Proofs + All Flagship Demos A–G PASS)**; Phase 6–7 physical Alveo V80 board bring-up staged via `boards/v80/build_v80.tcl`.

| Component | Spec | L1 Model | RTL / Generator | L3 Verilator+cocotb | Formal (SBY+Z3) | L4 Xilinx `xcup` Synth | Status |
|---|---|---|---|---|---|---|---|
| Common RTL & Interconnect | Done | Done | Done (SV) | **PASS** (2/2) | **PASS** (3/3 k-ind) | Done (68 / 55 LUT) | **Complete** |
| Hardcaml DSE Generators | Done | Done | Done (OCaml v0.17) | Slang 0 warn | N/A | Done (13/32/67 LUT, depth 2/4/5) | **Complete** |
| Subsystem A: Aether-RV64 | Done | Done | Done (SV, LVT-RF) | **PASS** (1.668 IPC) | N/A (Diff tested) | Done (14,571 LUT, 40 LUTRAM, 16 DSP) | **Complete** |
| Subsystem B: Aether-NIC | Done | Done | Done (SV, 512b) | **PASS** (200G, 7.68ns) | N/A | Done (2,760 LUT) | **Complete** |
| Subsystem C: Aether-Sched | Done | Done | Done (SV, 6-lane) | **PASS** (2.5ns / 7.5ns) | **PASS** (k-ind) | Done (45,287 LUT; BRAM opt ID'd) | **Complete** |
| Subsystem D: Aether-Hyp | Done | Done | Done (SV + Rust) | **PASS** (0-cyc ovhd) | **PASS** (k-ind) | Done (1,672 LUT) | **Complete** |
| Subsystem E: Aether-Store | Done | Done | Done (SV, NVMe+SQL) | **PASS** (17.96x red) | N/A | Done (6,994 LUT) | **Complete** |
| Subsystem F: Aether-MMU | Done | Done | Done (SV, Sv39) | **PASS** (1.6 Gtr/s) | **PASS** (k-ind) | Done (6,687 LUT) | **Complete** |
| Unified SoC + Demos A–G | Done | Done | Done (`aether_soc_top`) | **PASS** (All A–G) | Subsystem proofs | 78,696 LUT sum (3.06% V80) | **Complete** |
| C++23 SDK / Rust Ctl / RV64 FW | Done | Done | Done | **PASS** (`make sw`) | N/A | N/A | **Complete** |
