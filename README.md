# AETHER — Autonomous FPGA Computing Platform

**AETHER** is an FPGA-native, host-independent computing architecture that unifies six independently verifiable and benchmarkable hardware subsystems into a single coherent platform:

| ID | Subsystem | Codename | Primary RTL | Key Architectural Thesis |
|---|---|---|---|---|
| **A** | FPGA-Native RISC-V Processor | **Aether-RV64** | `rtl/cpu/` | Dual-issue RV64IMAC+Priv(M/S/U)+Sv39+`X_AETHER` core with BRAM/LUTRAM banked register file, GShare+BTB+RAS, store-to-load forwarding, and single-cycle accelerator dispatch |
| **B** | Programmable FPGA SmartNIC | **Aether-NIC** | `rtl/smartnic/` | 512-bit cut-through streaming datapath (200G–400G class), 2-cycle L2/L3/L4/RoCEv2/HW-RPC parser, programmable flow steering, QoS shaper, and zero-host network-to-scheduler dispatch |
| **C** | Hardware-Native Task Scheduler | **Aether-Sched** | `rtl/scheduler/` | Hardware DAG execution engine with O(1) parallel dependency wakeup matrix, EDF + priority multi-lane dispatch, nested accelerator-generated tasks, and sub-100 ns launch-and-return |
| **D** | FPGA Fabric Hypervisor | **Aether-Hyp** | `rtl/hypervisor/` | Hardware protection domains (`pd_id`), 1-cycle capability firewall across DMA/MMU/NIC/Storage/Scheduler, PR decoupler + state zeroization, interrupt rate limiting, and Rust control plane |
| **E** | Computational Storage Engine | **Aether-Store** | `rtl/storage/` | Autonomous NVMe SQ/CQ/PRP host controller with wire-speed 512-bit inline SQL predicate filter, hardware KV hash lookup, CRC32C, and direct storage-to-network/accelerator bypass |
| **F** | Hardware Memory Management | **Aether-MMU** | `rtl/memory/` | Multi-lane L1/L2 Sv39 + RISC-V IOMMU-style TLB (1-cycle hit, 4K/2M/1G pages), parallel hardware page table walker, `pd_id` isolation, and QoS-weighted HBM/DDR channel arbiter |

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
