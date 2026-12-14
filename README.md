# AETHER: A Hardware-Native Operating Architecture for Autonomous FPGA Computing

**AETHER** moves core operating-system and infrastructure responsibilities — scheduling, networking, address translation, multi-tenant isolation, and computational storage — directly into reconfigurable hardware, turning the FPGA into an **autonomous computing platform** rather than a host-managed peripheral accelerator.

Its primary contribution is not six isolated IP blocks, but their **integration into a single host-independent hardware operating architecture** where steady-state network-to-compute, storage-to-network, and multi-accelerator DAG pipelines execute with **zero external host CPU instructions**.

```mermaid
flowchart LR
    ETH["200G/400G Ethernet<br/>(v80_dcmac_adapter)"] <--> NIC["B: Aether-NIC<br/>512b Cut-Through + Net2Sched"]
    NIC -->|"Direct Task Desc (3 cyc)"| SCHED["C: Aether-Sched<br/>Hardware DAG + 6 Lanes"]
    CPU["A: Aether-RV64<br/>Dual-Issue RV64IMA + X_AETHER"] -->|"1-cyc aether.submit"| SCHED
    SCHED -->|"Multi-Lane Dispatch"| ACC["Accelerators & DPR vFPGA<br/>AI VecMAC | Crypto | FinTick"]
    SCHED --> STORE["E: Aether-Store<br/>NVMe P2P + 512b SQL Filter + KV"]
    STORE <--> SSD["NVMe SSDs<br/>(v80_pcie_nvme_p2p_bridge)"]
    STORE -->|"Filtered Stream"| NIC
    ACC -->|"Zero-Copy Reply"| NIC
    CPU & ACC & STORE --> HYP["D: Aether-Hyp<br/>Unforgeable pd_id + 1-cyc Firewall"]
    HYP --> MMU["F: Aether-MMU<br/>4-Lane Sv39 TLB + PTW + QoS"]
    MMU <--> HBM["HBM2e / DDR<br/>(v80_hbm_axi4_bridge)"]
```

---

## Verified Highlights at a Glance

> **Evidence-Level Discipline**: Every result is tagged — **L1** Analytical, **L3** Verilator 5.053 + cocotb 2.1 cycle-accurate RTL simulation *(ns converted at assumed 400 MHz clock)*, **L4** Yosys 0.69 Xilinx UltraScale+ (`xcup`) post-synthesis, **L5** `nextpnr-ecp5` real Post-Place-and-Route STA (40nm Lattice ECP5-85F), **L6** physical hardware *(local host CPU baselines measured on Apple Silicon; physical Alveo V80 + Vivado requires external hardware/license — see [LIMITATIONS.md](LIMITATIONS.md))*.

- **Zero-Host End-to-End Autonomous Pipelines (L3, `aether_soc_top`)**:
  - **Financial Tick-to-Trade**: `5 cyc (12.5 ns)` unloaded; **`p50 = 6.0 cyc (15.0 ns), p99 = 8.0 cyc (20.0 ns), p99.9 = 8.85 cyc`** under 20% randomized TX backpressure.
  - **Autonomous Network → AI Vector MAC RPC**: `8 cyc (20.0 ns)` unloaded; **`p50 = 9.0 cyc (22.5 ns), p99 = 11.0 cyc (27.5 ns)`** under backpressure — **0 external host CPU instructions, 0 host copies**.
  - **Computational Storage SQL Server**: 512-bit inline predicate filter reduces raw NVMe scan traffic by **9.14×–17.96×** directly on the wire before DRAM.
- **10,000-Cycle Full-SoC Stress & Security Verification (L3)**:
  - **0 deadlocks, 0 packet loss (`409/409` verified + `86` malformed dropped), 0 security leaks (`425/425` adversarial cross-tenant spoofing attacks blocked)**, and **1,089 concurrent RV64 `X_AETHER` loops** (`1,499` tasks dispatched) under randomized Ethernet TX & HBM backpressure.
- **Formal Proofs & CPU Differential Verification**:
  - **8/8 SymbiYosys + Z3 k-induction formal proofs** passing (dependency ordering, zero cross-tenant firewall bypass, unforgeable `pd_id` + DPR clamp, zero-stale `IOTINVAL_PD`, skid buffer, sync FIFO, WDRR arbiter, credit link).
  - **Full RV64IMAC (mixed-width 16b/32b dual-issue)**: RV64IMA compliance + **4,885-insn** diff fuzzer + native `rustc --target riscv64imac-unknown-none-elf -C opt-level=2` (16-bit RVC enabled!) CoreMark-style Rust kernel (CRC-16 + 4-state FSM + 4×4 Matrix MAC): **-26.61% code-size reduction** (`1,308 → 960 B`, 174 RVC + 153 RV32), **1,512 bit-exact commits (`1.029 IPC`, 325 mixed-width dual-issue cycles, 0 mismatches)**; unrolled ALU DSE achieves **1.668 IPC (+66.8%) for +12.3% LUTs**.
  - **Live Runtime DPR Persona Swap & Deeper SmartNIC Offload**: verified real in-flight draining (`SLOT_DRAIN`), `IOTINVAL_PD` flush, secret register zeroization to `0x0`, forged-bitstream `SLOT_FAULT` quarantine, live Persona `0 → 1` swap, wire-speed **IPv6 (`0x86DD`)** parsing, **RFC 1071 IPv4 TX checksum generation**, and 1-cycle **RoCEv2 PSN / TCP SEQ** connection tracking.
- **FPGA Resource Efficiency (L4 `xcup`) & Closed-Loop Post-P&R Timing (L5 `nextpnr-ecp5`)**:
  - **37,211 LUTs, 21,098 FFs, 380 LUTRAMs, 20 DSP48E2** across all 6 subsystems + 3 accelerators (**-52.7% LUTs / -51.1% FFs** vs initial 78,696 LUTs / 43,142 FFs; `1.45%` raw Alveo V80 LUTs, **~70–80% realistic usable tenant headroom** after static shell, DFX pblocks, and routing density).
  - **11/12 real `nextpnr-ecp5` L5 Post-P&R closures** on 40nm LUT4 silicon — including closed-loop P&R optimization (`EXP-009`): `aether_dep_matrix` (**43.3 → 77.7 MHz, +79.5%**, 26 → 12 lvls), `aether_bpu` (**76.9 → 113.3 MHz, +47.3%**, **6,216 → 72 FFs, -98.8%**), `aether_skid_buf` (**389.9 MHz**), `aether_pr_decoupler` (**215.8 MHz**), 512b IPv4/IPv6 `aether_pkt_parser` (**185.6 MHz**, 3 lvls), 512b `aether_sql_filter` (**190.2 MHz**, 3 lvls), 16-entry `aether_tlb` (**138.6 MHz**).
  - **Apples-to-Apples Competitor Baselines**: Aether parser + classifier (`1,359 LUT`) vs Corundum `rx_hash` + `rx_checksum` (`2,179 LUT`, same L4 `xcup` flow); Aether `aether_tlb` (`1,605 LUT`, +`pd_id` +`IOTINVAL_PD`) vs `riscv-iommu-zero` IOTLB (`1,192 LUT`); Aether-Sched (`7.5 ns` null RT) vs local C++23 lock-free SPSC polling (`125 ns p50 / 250 ns p99`, L6) and OS condvar wakeup (`3.96 µs p50 / 37.4 µs p99`, L6).

---

## Six Integrated Subsystems

| ID | Subsystem | Conventional Equivalent | Primary RTL | Key Architectural Thesis |
|---|---|---|---|---|
| **A** | **Aether-RV64** | Application CPU / Control Plane | `rtl/cpu/` | Dual-issue RV64IMA+Zicsr+Priv(M/S/U)+Sv39+`X_AETHER` core with LVT 4R2W LUTRAM register file, GShare+BTB+RAS, store-to-load forwarding, and single-cycle accelerator dispatch |
| **B** | **Aether-NIC** | SmartNIC / Network Stack | `rtl/smartnic/` | 512-bit cut-through streaming datapath (200G–400G class), L2/L3/L4/RoCEv2/HW-RPC parser, programmable flow steering, token-bucket QoS, and zero-host `Net2Sched` dispatch |
| **C** | **Aether-Sched** | OS Task & DAG Scheduler | `rtl/scheduler/` | Hardware DAG execution engine with O(1) parallel dependency wakeup matrix, split-metadata LUTRAM descriptor store, 6 parallel dispatch lanes, and sub-100 ns launch-and-return |
| **D** | **Aether-Hyp** | Fabric Hypervisor | `rtl/hypervisor/` | Hardware protection domains (`pd_id`), 1-cycle capability firewall, live DPR decoupler + in-flight draining + deterministic secret zeroization, IRQ flood limiter, and Rust control plane |
| **E** | **Aether-Store** | Computational Storage Stack | `rtl/storage/` | Autonomous NVMe 2.0 SQ/CQ/PRP host controller with wire-speed 512-bit inline SQL predicate filter, reset-free LUTRAM KV hash index, and direct storage-to-network bypass |
| **F** | **Aether-MMU** | MMU / IOMMU | `rtl/memory/` | 4-lane Sv39 L1 TLB (1-cycle hit, 4K/2M/1G pages), autonomous 3-level hardware PTW, zero-stale `IOTINVAL_PD`, and QoS-weighted HBM/DDR memory arbiter |
| **SoC** | **Aether-SoC** | Integrated Computer | `rtl/soc/` + `boards/v80/` | Unified autonomous SoC + AI/Crypto/Financial accelerators + verified AMBA AXI4 HBM, async 200G DCMAC CDC, and PCIe Gen5 NVMe P2P hardware bridges |

---

## Teaching & Engineering Philosophy

This repository is constructed **as a complete rebuild-from-commits engineering curriculum** as well as a research platform. Every commit (`M01`–`M19`) corresponds to a clean, self-contained milestone following:

```text
Specification → Analytical Model → Interface Contract → RTL Implementation →
Unit, Differential & Stress Verification → Formal Proofs (SVA/SBY) →
FPGA Synthesis (xcup) & Post-P&R (ecp5) → Benchmarking & DSE → System Integration
```

Read [GUIDE.md](GUIDE.md) to walk through `git log --reverse` commit by commit and rebuild every subsystem from scratch.

---

## Technology Stack

- **SystemVerilog (SV-2017/2023)**: Primary synthesizable hardware implementation across all 6 subsystems, accelerators, interconnect, SoC, and Alveo V80 bridges (`slang 12.0`: 0 errors, 0 warnings).
- **OCaml / Hardcaml (`v0.17.0`)**: Parameterized hardware generation and automated DSE (`rtl/generators/hardcaml/`).
- **Python / cocotb + Verilator (`5.053`)**: Cycle-accurate RTL simulation, RV64 differential fuzzing, protocol compliance, and 10,000-cycle SoC stress verification.
- **SymbiYosys + Z3 (`4.15.5`)**: Unbounded k-induction formal verification (8/8 proofs passing).
- **Yosys (`0.69+190`, `read_slang`) + `nextpnr-ecp5`**: Xilinx UltraScale+ (`xcup`) post-synthesis profiling (L4), Lattice ECP5-85F real Post-Place-and-Route STA (L5), plus AMD Vivado/Versal Tcl & XDC collateral for Alveo V80 (`boards/v80/`).
- **C++23**: Analytical Roofline/queueing models, host dispatch microbenchmarks, and device runtime SDK (`software/runtime/cpp/`).
- **Rust**: Memory-safe hypervisor control plane (`software/runtime/rust/`) + bare-metal `riscv64imac-unknown-none-elf` binary verification.
- **C & RISC-V Assembly**: Bare-metal RV64 boot firmware and trap handlers (`firmware/`).

---

## Quick Start

```bash
# 1. Build & run C++23 analytical performance ceilings (L1) + power model (L1/L4)
make models && python3 benchmarks/models/aether_power_model.py

# 2. Static SV-2023 elaboration & lint across all 43 RTL/accelerator/V80 files
make lint

# 3. Run all 8 SymbiYosys + Z3 k-induction formal proofs
make formal

# 4. Run all 12 Verilator + cocotb suites (unit, RV64 compliance/fuzz/Rust ELF, V80 bridges/DPR, 10k stress)
make test

# 5. Run Flagship End-to-End Demonstrations A–G on unified aether_soc_top
make demos

# 6. Build & test C++23 SDK and Rust hypervisor control plane
make sw

# 7. Optional: Xilinx xcup synthesis (L4), competitor synthesis (L4), and ECP5 Post-P&R (L5)
make synth
python3 synthesis/scripts/synth_competitors.py
python3 synthesis/scripts/pnr_ecp5.py
```

---

## Documentation Index

| Document | Contents |
|---|---|
| [GUIDE.md](GUIDE.md) | Step-by-step teaching guide mapped 1-to-1 to git commits (`M01`–`M19`) |
| [SPEC.md](SPEC.md) | Formal platform & subsystem architectural specifications |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Unified SoC architecture, datapaths, clocking, and FPGA-native trade-offs |
| [PERFORMANCE_MODELS.md](PERFORMANCE_MODELS.md) | Analytical ceilings, Roofline models, queueing latency, and V80 resource budgets |
| [BENCHMARKS.md](BENCHMARKS.md) | Evidence-classified scorecard (L1/L3/L4/L5/L6), 10k-cycle tail latency, power model, and competitors |
| [VERIFICATION.md](VERIFICATION.md) | Slang lint, 8/8 formal proofs, RV64 compliance/fuzz/Rust ELF, DPR, and 10k-cycle stress report |
| [SECURITY.md](SECURITY.md) | Multi-tenant threat model, hardware isolation proofs, and documented physical limitations |
| [RESOURCE_UTILIZATION.md](RESOURCE_UTILIZATION.md) | Optimized Xilinx `xcup` (L4), apples-to-apples competitors, and real `nextpnr-ecp5` Post-P&R (L5) |
| [PHYSICAL_DESIGN.md](PHYSICAL_DESIGN.md) | Alveo V80 floorplanning, usable tenant headroom caveat, V80 protocol bridges, and Vivado/Versal flow |
| [EXPERIMENTS.md](EXPERIMENTS.md) | Structured engineering experiment log (`EXP-001`–`EXP-008`: hypotheses, measurements, decisions) |
| [REFERENCES.md](REFERENCES.md) | Exact pinned competitor revisions, architectures, and licensing |
| [LIMITATIONS.md](LIMITATIONS.md) | Honest accounting of simulation vs physical V80 hardware gaps and side-channel boundaries |
| [REPRODUCIBILITY.md](REPRODUCIBILITY.md) | Exact commands, tool versions, and seeds to reproduce every table and artifact |
| [ROADMAP.md](ROADMAP.md) & [STATUS.md](STATUS.md) | Milestone status across `M01`–`M19` and next physical Alveo V80 deployment milestone |
