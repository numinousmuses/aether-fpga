# Development Roadmap (`ROADMAP.md`)

- **Phase 1 — Foundations** *(In Progress)*: Monorepo, pinned competitor baselines, EDA/lint/sim/formal/synth automation, specifications, C++23 analytical performance models.
- **Phase 2 — Common RTL, Interconnect & Hardcaml Generators**: `aether_pkg`, skid buffers, sync/CDC FIFOs, WDRR QoS arbiter, credit flow control, split control/streaming crossbar, Hardcaml DSE generators.
- **Phase 3 — Standalone Subsystems (A–F)**:
  - Subsystem A: Aether-RV64 Dual-Issue FPGA-Native RISC-V Processor + Differential Verification
  - Subsystem B: Aether-NIC 512-bit Programmable SmartNIC + Direct Net→Sched Fast Path
  - Subsystem C: Aether-Sched Hardware DAG Task Scheduler + SBY Formal Proofs
  - Subsystem D: Aether-Hyp FPGA Fabric Hypervisor + SBY Isolation Proofs + Rust Control Plane
  - Subsystem E: Aether-Store Computational Storage (NVMe + Inline SQL Filter + KV Engine)
  - Subsystem F: Aether-MMU Shared Virtual Memory (L1/L2 Sv39 TLB + PTW + QoS) + SBY Proofs
- **Phase 4 — Unified SoC, Accelerators & Software Stack**: AI Vector MAC, Crypto, and Financial Order-Book accelerators; `aether_soc_top`; C++23 runtime; Rust CLI; bare-metal RV64 firmware.
- **Phase 5 — Flagship End-to-End Demonstrations (A–G)**: Autonomous Net→Accel, AI Inference DAG, Computational Storage SQL Server, Multi-Tenant Cloud, Financial Tick-to-Trade, Autonomous RV64/Linux-ready Control.
- **Phase 6 — Synthesis, DSE Sweeps & Scorecard**: Yosys `synth_xilinx -family xcup` across all subsystems + SoC, Pareto DSE sweeps, competitor baseline synthesis comparisons, publication-grade reports.
- **Phase 7 — Physical Alveo V80 Deployment** *(Requires Vivado + V80 Hardware)*: Post-P&R timing closure, on-board 200G/400G + NVMe + HBM2e measurements.
