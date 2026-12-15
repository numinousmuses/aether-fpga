# Project Status (`STATUS.md`)

**Last Updated**: 2026-12-14  
**Positioning**: **AETHER: A Hardware-Native Operating Architecture for Autonomous FPGA Computing**  
**Repository**: `https://github.com/numinousmuses/aether-fpga` (public)  
**Overall Status**: **All Locally Achievable Milestones (M01-M23) Complete & Verified** with 0 Slang lint warnings across 45 SV files, **8/8** SymbiYosys k-induction formal proofs, **12/12** Verilator+cocotb suites (including RV64IMAC mixed-width RVC compliance/fuzz/native Rust CoreMark-style bench, IPv6/RFC1071/RoCEv2 SmartNIC, V80 AXI4/DCMAC/PCIe-P2P bridges, live DPR persona swap, and 10,000-cycle SoC stress test), **Flagship Demos A-G PASS**, **L4 Xilinx `xcup` optimized to 37,211 LUTs (-52.7%) / 21,098 FFs (-51.1%)**, and **11/12 closed-loop L5 `nextpnr-ecp5` Post-P&R closures**.  
**Next Milestone**: Physical AMD Alveo V80 + Vivado deployment (`boards/v80/build_v80.tcl`) once target FPGA hardware and Vivado license are available.

| Component | Spec & L1 Model | RTL / Generator | L3 Verilator+cocotb | Formal (SBY+Z3) | L4 Xilinx `xcup` Synth | L5 `nextpnr-ecp5` P&R | Status |
|---|---|---|---|---|---|---|---|
| Common RTL & Interconnect | Done | Done (SV) | **PASS** (2/2) | **PASS** (4/4 k-ind) | 68 / 55 LUT | **389.9 / 90.3 MHz** | **Complete** |
| Hardcaml DSE Generators | Done | Done (OCaml v0.17) | Slang 0 warn | N/A | 13 / 32 / 67 LUT (depth 2/4/5) | N/A | **Complete** |
| Subsystem A: Aether-RV64 | Done | Done (SV, RV64IMAC) | **PASS** (1.668 IPC, 4,885 fuzz, RVC Rust -26.6%) | Diff verified | **11,785 LUT**, **4,461 FF**, 130 LUTRAM, 16 DSP | `bpu`: **113.3 MHz** (-98.8% FF) | **Complete** |
| Subsystem B: Aether-NIC | Done | Done (SV, IPv4/v6+RoCEv2) | **PASS** (200G, IPv6, RFC1071, OOO track) | N/A | **3,086 LUT**, 4 LUTRAM | `parser`: **185.6 MHz** (3 lvls) | **Complete** |
| Subsystem C: Aether-Sched | Done | Done (SV, LUTRAM) | **PASS** (2.5 ns / 7.5 ns) | **PASS** (k-ind) | **11,238 LUT** (-75.2%), 114 LUTRAM | `dep_matrix`: **77.7 MHz** (+79.5%) | **Complete** |
| Subsystem D: Aether-Hyp + DPR | Done | Done (SV + Rust) | **PASS** (0-cyc ovhd + Live DPR swap) | **PASS** (2/2 k-ind) | 1,672 LUT | **215.8 / 89.8 MHz** | **Complete** |
| Subsystem E: Aether-Store | Done | Done (SV, LUTRAM) | **PASS** (17.96× filter) | N/A | **2,018 LUT** (-71.1%), 132 LUTRAM | `sql_filter`: **190.2 MHz** | **Complete** |
| Subsystem F: Aether-MMU | Done | Done (SV, Sv39) | **PASS** (1.6 Gtr/s) | **PASS** (k-ind) | 6,687 LUT | `tlb`: **138.6 MHz** | **Complete** |
| Alveo V80 Bridges (AXI4/DCMAC/P2P) | Done | Done (`boards/v80/`) | **PASS** (3/3 bridges) | N/A | Vivado Tcl + XDC ready | N/A | **Complete (RTL)** |
| Unified SoC + Demos A-G + 10k Stress | Done | Done (`aether_soc_top`) | **PASS** (0 deadlocks, 0 loss, 0 leaks) | 8/8 subsystem proofs | **37,211 LUT** (1.45% V80; ~70-80% usable headroom) | Accels: **139.9 / 194.0 MHz** | **Complete (L1-L5)** |
| C++23 SDK / Rust Ctl / Power Model | Done | Done | **PASS** (`make sw`) | N/A | L1/L4 Power: **48.15 W** est. | L6 Host bench: **125 ns** | **Complete** |
