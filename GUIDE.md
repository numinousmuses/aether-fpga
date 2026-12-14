# AETHER Rebuild-From-Commits Teaching Guide

This guide explains how **AETHER** is built from first principles so that a hardware engineer or computer architecture student can walk through `git log --reverse` commit by commit and understand **why** every architectural decision was made.

## How to Study This Repository

Each commit follows a strict pedagogical pattern:
1. **Problem Statement**: What bottleneck in conventional host-centric FPGA systems are we eliminating?
2. **FPGA-Physical Insight**: Why does a textbook ASIC design map poorly to 6-input LUTs, synchronous BRAM/URAM, DSP slices, and long routing tracks — and how do we redesign it for FPGA fabric?
3. **Interface Contract First**: Clear SystemVerilog structs, valid/ready handshake semantics, and skid-buffer timing boundaries before writing datapath logic.
4. **Implementation with Inline Rationale**: RTL comments explain critical paths, hazard forwarding, backpressure, and BRAM inference patterns.
5. **Verification & Formal Proof**: Every module ships with cocotb + Verilator tests and (for control/isolation critical engines) SymbiYosys formal proofs before moving on.
6. **Measurement & Evidence Level**: Every performance number is tagged with its exact evidence level (1 = Analytical, 3 = Cycle-Accurate RTL Sim, 4 = Post-Synthesis `xcup`, etc.).

## Commit-by-Commit Curriculum Map

| Milestone | Commit Focus | Core Concepts Taught |
|---|---|---|
| **M01** | Monorepo, Toolchain & Pinned Baselines | Reproducible benchmarking, competitor revision pinning, EDA automation (`slang`, `verilator`, `yosys`, `sby`, `cocotb`) |
| **M02** | Platform Specifications & C++23 Analytical Models | Roofline modeling, Little's Law queueing, FPGA LUT/BRAM/URAM scaling, Alveo V80 resource budgeting |
| **M03** | Common RTL Primitives, Interfaces & Interconnect | Zero-bubble skid buffers, Gray-code CDC FIFOs, WDRR QoS arbitration, unified `aether_pkg`, split control/streaming interconnect |
| **M04** | Hardcaml Parameterized Hardware Generators | Functional hardware generation in OCaml/Hardcaml for automated DSE (schedulers, crossbars, TLB sweeps) |
| **M05** | Subsystem A — Aether-RV64 FPGA-Native CPU | Dual-issue superscalar RV64IMAC+Priv, BRAM-friendly banked RF, GShare+BTB+RAS, store forwarding, `X_AETHER` accelerator ISA, differential verification |
| **M06** | Subsystem B — Aether-NIC Programmable SmartNIC | 512-bit cut-through pipeline, 2-cycle L2–L4/RoCEv2/HW-RPC parser, flow steering TCAM/hash, token-bucket QoS, direct network-to-scheduler dispatch |
| **M07** | Subsystem C — Aether-Sched Hardware Task Scheduler | Hardware DAG dependency wakeup matrix, O(1) ready detection, EDF + priority multi-lane dispatch, formal proof of dependency & exactly-once invariants |
| **M08** | Subsystem D — Aether-Hyp Fabric Hypervisor | Hardware protection domains (`pd_id`), 1-cycle capability firewall, PR decoupler + BRAM zeroization, interrupt rate-limiting, formal proof of cross-tenant isolation, Rust control plane |
| **M09** | Subsystem E — Aether-Store Computational Storage | Autonomous NVMe SQ/CQ/PRP engine, wire-speed 512-bit SQL predicate filter, hardware KV hash lookup, CRC32C, storage-to-network bypass |
| **M10** | Subsystem F — Aether-MMU Hardware Memory Manager | Multi-lane L1/L2 Sv39 TLB (4K/2M/1G), parallel hardware page table walker, `SFENCE.VMA` invalidation, HBM/DDR QoS arbiter, formal permission proof |
| **M11** | Accelerators, Unified SoC, Firmware & Software | Vector/AI MAC, Crypto, and Financial Tick-to-Trade accelerators; unified `aether_soc_top`; C++23 runtime; Rust CLI; RV64 bare-metal firmware |
| **M12** | Flagship End-to-End Demonstrations (A–G) | Autonomous Net→Accel, AI Inference DAG, Computational Storage SQL Server, Multi-Tenant Cloud Isolation, Financial Tick-to-Trade, RV64 Autonomous Control |
| **M13** | Xilinx UltraScale+ Synthesis, DSE Sweeps & Scorecard | Yosys `synth_xilinx -family xcup` LUT6/FF/BRAM/DSP profiling, Pareto DSE sweeps, competitor baseline comparison, full final documentation |
| **M14** | Scheduler & Storage LUTRAM Area Optimization | Reset-free distributed RAM inference (`RAM32M16`/`RAM64X1S`), metadata/payload split: -75.2% Scheduler LUTs, -71.1% Storage LUTs, -49.6% total shell LUTs |
| **M15** | RV64IMA Compliance, 5k-Insn Diff Fuzzer & Real Rust ELF | Golden RV64IMA simulator catching a real `ALU_SRA` SV signed-coercion bug; 4,885-insn random diff fuzz; real `rustc riscv64imac` binary verified bit-exact (1.494 IPC) |
| **M16** | Alveo V80 Protocol Bridges, Live DPR Swap & 8/8 Formal Proofs | AMBA AXI4 HBM bridge, async dual-clock 200G DCMAC CDC, PCIe Gen5 NVMe P2P bridge, live runtime DPR persona swap + in-flight drain + secret zeroization, 8/8 SymbiYosys k-induction proofs |
| **M17** | 10,000-Cycle Full-SoC Stress, Bugfixes & Tail-Latency Suite | Caught & fixed 3 real integration bugs (autonomous slot reaper, RPC reply leak, TX FIFO); 10k-cycle backpressure stress test with 0 deadlocks, 0 drops, 0 leaks, p50/p99/p99.9 histograms |
| **M18** | Level 5 ECP5 Post-P&R, Competitor Synthesis & Power Model | Real `nextpnr-ecp5` routed Fmax (L5), apples-to-apples `riscv-iommu-zero` & Corundum `xcup` synthesis (L4), host C++23 dispatch microbenchmark (L6), and analytical XPE-class power model (L1/L4) |
| **M19** | Architecture Repositioning & Full End-to-End Regression | Complete documentation alignment around AETHER's hardware-native OS thesis, honest usable-fabric headroom analysis, and 100% passing full regression |
| **M20** | Closed-Loop L5 `nextpnr-ecp5` P&R Critical-Path Closure | Carry-chain `v & (~v+1)` priority isolation in `aether_dep_matrix` (+79.5% Fmax: 43.3 → 77.7 MHz, 26 → 12 lvls) & reset-free LUTRAM `aether_bpu` (+47.3% Fmax: 76.9 → 113.3 MHz, -98.8% FFs) |
| **M21** | Full RV64C (16b Compressed) Dual-Issue & Native Rust Benchmark | `aether_rvc_decoder.sv` + mixed-width 16b/32b dual-issue + straddle fetch; native `rustc` RV64IMAC CoreMark-style benchmark (-26.6% code size, 1,512 bit-exact commits, 1.029 IPC) |
| **M22** | Deeper SmartNIC Offload (IPv6, RFC 1071 TX Csum, RoCEv2/TCP) | Single-beat IPv6 (`0x86DD`) parsing, hardware RFC 1071 IPv4 TX checksum generator, and 16-entry LUTRAM RoCEv2 BTH PSN / TCP SEQ out-of-order tracker |
| **M23** | Final Full-Platform L4/L5 Re-Synthesis & Documentation Sync | Re-verified 37,211-LUT (-52.7%) / 21,098-FF (-51.1%) shell, 100% passing regression across 8/8 formal proofs & 12/12 simulation suites |
