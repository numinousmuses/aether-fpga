# Reference Architectures & Pinned Competitor Baselines (`REFERENCES.md`)

All open-source competitor repositories are pinned to exact git commits in [baselines/manifest.json](baselines/manifest.json) and can be reproducibly cloned via `python3 baselines/scripts/fetch_baselines.py`.

## Pinned Open-Source Baselines (Verified 2026-12-14)

| Category | System | Repository | Pinned Commit SHA | Primary Focus & Architectural Comparison Point |
|---|---|---|---|---|
| **CPU** | Two Sigma FROST | `twosigma/frost` | `24581ed6e4a4` | Two-wide OoO RV64GCB+V (VLEN 256) in SystemVerilog, boots Debian 13, 5.57 CoreMark/MHz (Apache-2.0) |
| **CPU** | Berkeley BOOM | `riscv-boom/riscv-boom` | `53cf7ac2fff6` | Classic ASIC-style Chisel OoO RV64; high IPC (~3–6 CoreMark/MHz) but very large LUT footprint & low FPGA Fmax (~50–100 MHz) |
| **CPU** | OpenHW CVA6 | `openhwgroup/cva6` | `0087380f62ea` | 6-stage Linux-capable RV64GC SystemVerilog core (~100–150 MHz on US+); Linux MMU/priv baseline |
| **CPU** | VexiiRiscv | `SpinalHDL/VexiiRiscv` | `2fd8f740439b` | Configurable SpinalHDL FPGA-friendly scalar/superscalar RV64; Pareto-frontier reference |
| **CPU** | XiangShan | `OpenXiangShan/XiangShan` | `6053167b3e76` | High-IPC superscalar OoO RV64 (ASIC-first); demonstrates cost of wide OoO on FPGA |
| **SmartNIC** | Corundum | `corundum/corundum` | `1ca0151b97af` | Leading open-source 100G FPGA NIC (Verilog, DMA + TDMA scheduler + PTP); standalone `rx_hash.v` measured at 1,768 LUTs (`xcup` L4) |
| **SmartNIC** | AMD OpenNIC | `Xilinx/open-nic` | `90027ee3f447` | AMD reference 100G NIC platform + QDMA |
| **SmartNIC** | AMD OpenNIC Shell | `Xilinx/open-nic-shell` | `940907fc99fc` | Static shell for user boxes on Alveo cards |
| **SmartNIC** | ESnet SmartNIC | `esnet/esnet-smartnic-hw` | `c83a72779ae7` | P4-programmable open-source SmartNIC shell |
| **SmartNIC** | DPDK | `DPDK/dpdk` | `ddb3b0c47d17` | Host-CPU kernel-bypass packet processing baseline |
| **Virt/Sched** | Coyote v2 | `fpgasystems/Coyote` | `4f140fcf340a` | State-of-the-art FPGA OS shell (vFPGAs, TLB, RDMA, PR, host queues); primary integrated competitor |
| **Virt** | AmorphOS | `afkhawaja/amorphos` | `a9b7eee29b6d` | Spatial multi-tenant FPGA virtualization & protection domains |
| **Virt/Sched** | microShell | `TUM-DSE/microShell` | `7b3602b1dca3` | Lightweight low-latency FPGA virtualization & task dispatch shell |
| **Virt** | OS4C | `UIUC-ChenLab/OS4C` | `e8012f185a0e` | Operating system abstractions for cloud FPGAs |
| **Storage** | FPGA NVMe Driver | `mcrl/NVMe` | `789c8caf419f` | Hardware NVMe host controller RTL baseline |
| **Storage** | SPDK | `spdk/spdk` | `b46ac3316ae3` | Host-CPU user-space polled NVMe baseline |
| **Storage** | liburing | `axboe/liburing` | `9fe931bdba6e` | Linux async I/O (`io_uring`) baseline |
| **Memory** | RISC-V IOMMU Spec | `riscv-non-isa/riscv-iommu` | `78fcc19e99da` | Authoritative RISC-V IOMMU translation & fault specification |
| **Memory** | RISC-V IOMMU Zero | `guoren83/riscv-iommu-zero` | `18ad30a7d2fd` | Open-source RTL implementation of RISC-V IOMMU |

## Academic & Commercial Reference Points (Literature / Comparative Context Only)
- **Cascabel 2** (Springer 2022, DOI: `10.1007/s11265-022-01759-2`): Hardware task scheduling for heterogeneous FPGAs.
- **Coyote v2** (arXiv: `2504.21538`): Virtualized multi-tenant FPGA shell with shared virtual memory & RoCEv2.
- **SNAcc** (DOI: `10.1145/3731599.3767412`) & **INSIDER** (USENIX ATC'19): In-storage / computational storage FPGA architectures.
- **FlexiMem**: Flexible Shared Virtual Memory for PCIe-attached FPGAs.
- **Microsoft Azure Boost / NVIDIA BlueField-3 / AMD Pensando**: Commercial DPU architectural comparisons (not directly reproducible on open hardware; cited strictly as comparative design context).
