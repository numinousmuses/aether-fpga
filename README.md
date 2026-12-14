# AETHER: A Hardware-Native Operating Architecture for Autonomous FPGA Computing

**AETHER** moves core operating-system and infrastructure responsibilities — scheduling, networking, address translation, multi-tenant isolation, and computational storage — directly into reconfigurable hardware, turning the FPGA into an **autonomous computing platform** rather than a host-managed peripheral accelerator.

Its primary contribution is not six isolated IP blocks, but their **integration into a single host-independent hardware operating architecture** where steady-state network-to-compute, storage-to-network, and multi-accelerator DAG pipelines execute with **zero external host CPU instructions**:

| ID | Subsystem | Conventional Equivalent | Primary RTL | Key Architectural Thesis |
|---|---|---|---|---|
| **A** | **Aether-RV64** | Application CPU / Control Plane | `rtl/cpu/` | Dual-issue RV64IMA+Zicsr+Priv(M/S/U)+Sv39+`X_AETHER` core with LVT 4R2W LUTRAM register file, GShare+BTB+RAS, store-to-load forwarding, and single-cycle accelerator dispatch |
| **B** | **Aether-NIC** | SmartNIC / Network Stack | `rtl/smartnic/` | 512-bit cut-through streaming datapath (200G–400G class), L2/L3/L4/RoCEv2/HW-RPC parser, programmable flow steering, token-bucket QoS, and zero-host `Net2Sched` dispatch |
| **C** | **Aether-Sched** | OS Task & DAG Scheduler | `rtl/scheduler/` | Hardware DAG execution engine with O(1) parallel dependency wakeup matrix, split-metadata LUTRAM descriptor store, 6 parallel dispatch lanes, and sub-100 ns launch-and-return |
| **D** | **Aether-Hyp** | Fabric Hypervisor | `rtl/hypervisor/` | Hardware protection domains (`pd_id`), 1-cycle capability firewall, live DPR decoupler + in-flight draining + deterministic secret zeroization, IRQ flood limiter, and Rust control plane |
| **E** | **Aether-Store** | Computational Storage Stack | `rtl/storage/` | Autonomous NVMe 2.0 SQ/CQ/PRP host controller with wire-speed 512-bit inline SQL predicate filter, reset-free LUTRAM KV hash index, and direct storage-to-network bypass |
| **F** | **Aether-MMU** | MMU / IOMMU | `rtl/memory/` | 4-lane Sv39 L1 TLB (1-cycle hit, 4K/2M/1G pages), autonomous 3-level hardware PTW, zero-stale `IOTINVAL_PD`, and QoS-weighted HBM/DDR memory arbiter |
| **SoC** | **Aether-SoC** | Integrated Computer | `rtl/soc/` + `boards/v80/` | Unified autonomous SoC + AI/Crypto/Financial accelerators + AMBA AXI4 HBM, 200G DCMAC CDC, and PCIe Gen5 NVMe P2P hardware bridges |

> **Evidence-Level Discipline**: Every metric in this repository is strictly tagged by evidence level — **L1** (Analytical), **L3** (Cycle-Accurate Verilator RTL Sim at assumed clock), **L4** (Yosys `xcup` Xilinx UltraScale+ Post-Synthesis), **L5** (`nextpnr-ecp5` Real Post-Place-and-Route STA on Lattice ECP5-85F), and **L6** (Physical Hardware — local host CPU dispatch baselines measured on Apple Silicon; physical AMD Alveo V80 + Vivado deployment requires external hardware/license, documented in [LIMITATIONS.md](LIMITATIONS.md)).

---

## Teaching & Engineering Philosophy

This repository is constructed **as a complete engineering curriculum** as well as a research platform. Every commit in git history corresponds to a clean, self-contained engineering milestone following a disciplined flow:

```
Specification → Analytical Model → Interface Contract → RTL Implementation →
Unit & Differential Verification → Formal Proofs (SVA/SBY) → FPGA Synthesis (xcup) →
Benchmarking & DSE → System Integration
```

Read [GUIDE.md](GUIDE.md) to follow the project commit-by-commit and rebuild every subsystem from scratch.

---

## Technology Stack

- **SystemVerilog (SV-2017/2023)**: Primary synthesizable hardware implementation across all 6 subsystems, interconnect, DMA, and SoC.
- **OCaml / Hardcaml**: Parameterized hardware generation and design-space exploration (`rtl/generators/hardcaml/`).
- **Python / cocotb + Verilator**: Cycle-accurate RTL simulation, differential testing, and microbenchmark harnesses.
- **SymbiYosys + Z3 / Bitwuzla**: Formal verification of safety, dependency ordering, cross-tenant isolation, and memory invalidation invariants.
- **Yosys (`read_slang` + `synth_xilinx -family xcup`)**: Open-source Xilinx UltraScale+ LUT6 / FDRE / RAMB36E2 / DSP48E2 / CARRY8 synthesis and logic-depth estimation (with Vivado/Versal Tcl & XDC collateral for Alveo V80 in `boards/v80/`).
- **C++23**: Analytical performance models, cycle-accurate Roofline/queueing simulators, and host/device runtime libraries.
- **Rust**: Memory-safe hypervisor control plane, capability manager, and platform orchestration CLI.
- **C & RISC-V Assembly**: Bare-metal boot firmware, trap handlers, and RV64 benchmark kernels.

---

## Quick Start

```bash
# 1. Inspect toolchain & build analytical performance models (Evidence Level 1)
make models

# 2. Lint all SystemVerilog with Slang + Verilator
make lint

# 3. Run cocotb + Verilator verification across all 6 subsystems + integrated SoC (Evidence Level 3)
make test

# 4. Run SymbiYosys formal proofs (scheduler, hypervisor, memory, common primitives)
make formal

# 5. Run Xilinx UltraScale+ synthesis across all subsystems (Evidence Level 4)
make synth

# 6. Build and test Rust hypervisor control plane & C++23 runtime/models
make sw
```

## Documentation Index

| Document | Contents |
|---|---|
| [GUIDE.md](GUIDE.md) | Step-by-step teaching guide mapped 1-to-1 to git commits |
| [SPEC.md](SPEC.md) | Formal platform & subsystem architectural specifications |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Unified SoC architecture, datapaths, clocking, and FPGA-native trade-offs |
| [PERFORMANCE_MODELS.md](PERFORMANCE_MODELS.md) | Analytical ceilings, Roofline models, queuing latency, and V80 resource budgets |
| [BENCHMARKS.md](BENCHMARKS.md) | Evidence-classified benchmark results and competitor comparisons |
| [VERIFICATION.md](VERIFICATION.md) | Unit, differential, integration, and formal proof methodology & results |
| [SECURITY.md](SECURITY.md) | Multi-tenant threat model, hardware isolation proofs, and documented physical limitations |
| [RESOURCE_UTILIZATION.md](RESOURCE_UTILIZATION.md) | Measured Xilinx UltraScale+ (`xcup`) synthesis LUT/FF/BRAM/DSP breakdown |
| [PHYSICAL_DESIGN.md](PHYSICAL_DESIGN.md) | Alveo V80 floorplanning, clock-domain strategy, timing closure, and Vivado/Versal flow |
| [EXPERIMENTS.md](EXPERIMENTS.md) | Structured engineering experiment log (hypotheses, DSE sweeps, retain/reject decisions) |
| [REFERENCES.md](REFERENCES.md) | Exact pinned competitor revisions, architectures, and licensing |
| [LIMITATIONS.md](LIMITATIONS.md) | Honest accounting of simulation vs hardware gaps, side-channel boundaries, and open work |
| [REPRODUCIBILITY.md](REPRODUCIBILITY.md) | Exact commands, tool versions, and seeds to reproduce every table and plot |
| [ROADMAP.md](ROADMAP.md) & [STATUS.md](STATUS.md) | Phase status, completed milestones, and ongoing optimization plan |
