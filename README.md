# AETHER

AETHER is a hardware operating system and compute platform built inside an FPGA.

On a normal PCIe-attached FPGA, the host CPU sits in the middle of almost everything. When a network packet arrives or a storage read finishes, the FPGA DMAs data across PCIe into host RAM, interrupts or wakes a CPU thread, waits for software to decide what to run next, and then takes another trip back across PCIe to launch an accelerator. Even with DPDK or user-space queues, that round trip costs roughly 1.5 to 12 microseconds, burns CPU cores on polling, and copies data over the PCIe bus twice.

AETHER moves those control-plane jobs onto the FPGA itself. Scheduling, packet parsing, virtual-to-physical address translation, multi-tenant memory isolation, and storage filtering all happen in hardware right next to the accelerators. Once the board is configured at boot, steady-state network, storage, and accelerator workloads run without any host CPU instructions.

The repo is written in SystemVerilog, OCaml/Hardcaml, Python (`cocotb`), C++23, and Rust. Every commit from `M01` through `M23` builds one piece of the system in order so you can read the git history like an engineering walkthrough.

## How the six subsystems fit together

Suppose a financial market-data packet arrives on 200G Ethernet, or a client sends a SQL scan request. Instead of crossing PCIe to a Linux kernel, the request stays on chip from wire to wire.

```text
200G Ethernet <-> Aether-NIC (parse, classify, QoS, RoCEv2/TCP track)
                      |
                      v  3 cycles
                 Aether-Sched (32-slot DAG matrix, 6 dispatch lanes) <--- Aether-RV64 (CPU)
                      |
        +-------------+-------------+
        v                           v
  Accelerators / DPR vFPGA     Aether-Store (NVMe P2P, 512-bit SQL filter, KV)
  (AI MAC, Crypto, FinTick)         |
        |                           v
        +------------> Aether-Hyp (unforgeable pd_id, 1-cycle firewall)
                            |
                            v
                       Aether-MMU (4-lane Sv39 TLB, hardware PTW, QoS arbiter)
                            |
                            v
                       HBM2e / DDR
```

Each block is built around 6-input LUTs, distributed LUTRAM, DSP slices, and hard carry chains instead of ASIC textbook designs.

### Aether-RV64 (`rtl/cpu/`)

Aether-RV64 is a dual-issue RV64IMAC processor that acts as the local control plane for setup, exceptions, and software task graphs.

Wide 4-way out-of-order ASIC cores map poorly to FPGAs because multi-port flip-flop register files and wide wakeup CAMs eat tens of thousands of LUTs and tank clock frequency. Aether-RV64 stays 2-wide in-order and uses a live-value-table (LVT) register file split across reset-free distributed LUTRAM banks (`40 RAM32M16` primitives for 4 read ports and 2 write ports). The branch predictor (`aether_bpu.sv`, GShare + 64-entry BTB + 8-entry RAS) also stores its tables in reset-free LUTRAM instead of flip-flops.

It includes two 16-bit RV64C (`Zca`) decoders (`aether_rvc_decoder.sv`) so it can dual-issue mixed 16-bit and 32-bit instructions in the same cycle and handle 32-bit instructions that cross an 8-byte fetch boundary. It also adds custom `X_AETHER` instructions (`aether.submit`, `aether.poll`, `aether.wait`, `aether.cap`) so software running on the core can launch and synchronize hardware accelerator DAGs in a single cycle without touching MMIO registers.

### Aether-NIC (`rtl/smartnic/`)

Aether-NIC is a 512-bit cut-through streaming datapath sized for 200G at 390.625 MHz (one 64-byte minimum Ethernet frame per clock cycle).

Instead of buffering an entire packet before inspecting headers, `aether_pkt_parser.sv` extracts Ethernet, optional 802.1Q VLAN, IPv4, IPv6 (`0x86DD`), UDP, TCP, and RoCEv2 fields in a single registered beat. It checks IPv4 header checksums on ingress (RFC 1071), computes valid IPv4 header checksums in hardware on autonomous TX replies, and tracks 16 active RoCEv2 PSN or TCP SEQ flows in 1 cycle (`aether_transport_track.sv`) to flag out-of-order or duplicate packets.

A programmable match-action table (`aether_flow_classifier.sv`) steers recognized RPC, financial tick, and SQL query packets straight into the hardware scheduler (`aether_net2sched.sv`) in 3 cycles.

### Aether-Sched (`rtl/scheduler/`)

Aether-Sched is a hardware DAG runtime with 32 task slots and 6 parallel dispatch lanes (CPU, AI vector MAC, crypto, network, storage, and financial order book).

Each task carries a 32-bit dependency bitmask. When any engine finishes task `k`, a single cycle of bitwise masking clears bit `k` across all waiting tasks at once. Ready tasks arbitrate by priority and earliest deadline, then dispatch to free engines in parallel.

Two FPGA-specific changes made this small and fast. First, splitting the 22-bit scheduling metadata (engine, priority, deadline) away from the 256-bit task descriptor payload let the descriptor array live in reset-free LUTRAM (`114 RAM32M16`) instead of 6 parallel 32-to-1 LUT mux trees. That dropped scheduler area from 45,287 LUTs down to 11,238 LUTs (75.2% smaller). Second, replacing a linear `for`-loop free-slot priority encoder with two's-complement bit isolation (`free_vec & (~free_vec + 1)`) mapped free-slot selection onto hard carry chains and cut combinational depth in half.

### Aether-Hyp (`rtl/hypervisor/`)

Aether-Hyp lets multiple tenants share one physical FPGA without trusting tenant logic.

Every vFPGA slot sits behind a static-shell decoupler (`aether_pr_decoupler.sv`) that stamps a hardware-owned protection domain ID (`pd_id`) onto every outgoing transaction. Even if a tenant tries to forge another tenant's `pd_id`, the static shell overwrites it before the request reaches the 1-cycle capability firewall (`aether_hyp_firewall.sv`), which checks active status, read/write/network/storage capability bits, address bounds, and resource quotas.

When a slot is torn down or swapped to a new accelerator persona (`aether_vfpga_dpr_slot_shell.sv`), the decoupler clamps the slot boundary, waits for real in-flight operations to drain to zero, sends an `IOTINVAL_PD` flush to the MMU, zeroes the slot's local secret registers, and verifies a bitstream authentication tag before re-enabling the slot. A bad tag quarantines the slot in `SLOT_FAULT`. A Rust control plane (`software/runtime/rust/`) enforces non-overlapping tenant address windows and logs lifecycle changes.

### Aether-Store (`rtl/storage/`)

Aether-Store builds 64-byte NVMe 2.0 submission queue entries and tracks completions in hardware (`aether_nvme_ctrl.sv`), separating the 1-cycle controller overhead from physical NAND flash read latency.

As raw 512-bit blocks stream back from an SSD, `aether_sql_filter.sv` evaluates 8 parallel 64-bit SQL predicates per cycle at 25.6 GB/s (400 MHz), dropping non-matching rows before they ever hit DRAM or the network. A companion 64-entry key-value hash engine (`aether_kv_engine.sv`) stores keys and values in reset-free LUTRAM (`132 RAM64X1S`) partitioned by `pd_id`.

### Aether-MMU (`rtl/memory/`)

Aether-MMU gives CPU cores, accelerators, networking, and storage a shared Sv39 virtual address space.

Four parallel 16-entry L1 TLB lanes (`aether_tlb.sv`) translate 4 KiB, 2 MiB, and 1 GiB pages in 1 cycle with `pd_id` tagging and 1-cycle domain invalidation (`IOTINVAL_PD` / `SFENCE.VMA`). On a miss, an autonomous 3-level hardware page table walker (`aether_ptw.sv`) fetches PTEs directly from memory without interrupting a host CPU. Downstream requests arbitrate into HBM or DDR through a weighted deficit round-robin QoS arbiter (`aether_mem_qos.sv`).

### Unified SoC and Alveo V80 bridges (`rtl/soc/`, `boards/v80/`)

`aether_soc_top.sv` connects all six subsystems to three built-in accelerators (an AI vector MAC unit, a crypto ARX hash unit, and a 16-symbol financial limit order book). Vendor-specific interfaces are isolated in `boards/v80/`, which provides a 5-channel AMBA AXI4 HBM master bridge (`v80_hbm_axi4_bridge.sv`), a dual-clock 390.625 MHz to 400 MHz Gray-code DCMAC Ethernet adapter (`v80_dcmac_adapter.sv`), and an 8-beat NVMe SQE plus BAR0 doorbell PCIe peer-to-peer bridge (`v80_pcie_nvme_p2p_bridge.sv`).

## What the measurements actually show

Because this project was built and verified on a workstation (Apple M5 Pro) without a proprietary AMD Vivado license or a physical Alveo V80 card, every number is tagged with its evidence level so simulation numbers are never confused with physical silicon:

- Level 1 (L1) is an analytical C++23 or Python model.
- Level 3 (L3) is cycle-accurate Verilator 5.053 + `cocotb` 2.1 RTL simulation. Nanosecond figures convert exact RTL cycle counts at an assumed 400 MHz Versal clock.
- Level 4 (L4) is post-synthesis resource utilization from Yosys 0.69 (`read_slang` + `synth_xilinx -family xcup`).
- Level 5 (L5) is real place, route, and static timing analysis via `nextpnr-ecp5` on a 40nm Lattice ECP5-85F (`--out-of-context`).
- Level 6 (L6) is physical hardware measurement. Locally, this covers our C++23 host CPU dispatch baselines; physical Alveo V80 board measurements have not been run.

### End-to-end latency and 10,000-cycle stress results

To test the integrated SoC under load, `test_soc_stress_deadlock.py` drives `aether_soc_top` for 10,000 consecutive cycles with mixed AI RPC packets, financial ticks, malformed Ethernet frames, 20% randomized Ethernet TX backpressure, 25% HBM backpressure, continuous Tenant 1 address-spoofing attacks, and a concurrent RV64 `X_AETHER` crypto loop.

All 409 valid network packets returned exact results with zero packet loss and zero deadlocks, 86 malformed packets were dropped cleanly, all 425 adversarial cross-tenant spoofing attempts were blocked, and the RV64 core completed 1,089 autonomous `X_AETHER` task loops (1,499 total tasks dispatched).

Running this stress test caught three real integration bugs that short demo tests missed. The scheduler originally left `reap_valid_i` tied low (which would exhaust all 32 slots after 32 tasks), slot reuse did not clear `rpc_want_reply_q` (leaking CPU crypto results onto Ethernet TX), and RPC TX replies were unbuffered (dropping replies under TX backpressure). Adding an autonomous hardware slot reaper, clearing reply flags on completion and reuse, and adding a 16-entry RPC TX FIFO fixed all three.

| Workload or baseline | Evidence | Unloaded | Sustained p50 | Sustained p99 | p99.9 | Host CPU instructions |
| --- | --- | --- | --- | --- | --- | --- |
| Financial tick-to-trade (`Eth -> NIC -> Sched -> OrderBook -> TX`) | L3 (400 MHz sim) | 5 cyc (12.5 ns) | 6.0 cyc (15.0 ns) | 8.0 cyc (20.0 ns) | 8.85 cyc (22.1 ns) | 0 |
| Autonomous AI vector MAC RPC (`Eth -> NIC -> Sched -> VecMAC -> TX`) | L3 (400 MHz sim) | 8 cyc (20.0 ns) | 9.0 cyc (22.5 ns) | 11.0 cyc (27.5 ns) | 11.75 cyc (29.4 ns) | 0 |
| Computational storage SQL server (`Eth -> NVMe -> SQL filter -> TX`) | L3 | 512 rows -> 56 matches (9.14x to 17.96x traffic cut) | - | - | - | 0 |
| Host C++23 lock-free SPSC polling dispatch (same die) | L6 (Apple M5 Pro) | 41 ns min | 125.0 ns | 250.0 ns | 583.0 ns | 100% polling core |
| Host C++23 OS condvar wakeup dispatch (same die) | L6 (Apple M5 Pro) | 2.92 us min | 3.96 us | 37.43 us | 1.23 ms | OS kernel + context switch |

Even before adding 1 to 2 microseconds of PCIe Gen5 round-trip latency, an on-die lock-free C++23 polling queue on an Apple M5 Pro takes 125 ns at p50 and 250 ns at p99, while an OS condvar wakeup takes 3.96 us at p50 and 1.23 ms at p99.9. Moving dispatch onto the FPGA eliminates both the bus crossing and software tail jitter.

### CPU, SmartNIC, and MMU benchmarks against pinned baselines

For the CPU, moving `Aether-RV64` from 1-wide scalar to 2-wide dual-issue raised throughput on an unrolled checksum kernel from 1.000 IPC to 1.668 IPC (+66.8%) while adding only 12.3% more LUTs, a 48.5% gain in IPC per LUT. Compiling a bare-metal Rust CoreMark-style kernel (bit-level CRC-16, 4-state FSM, and 4x4 matrix multiply-accumulate, not official EEMBC certified CoreMark) with native `rustc --target riscv64imac-unknown-none-elf -C opt-level=2` shrank `.text.entry` from 1,308 bytes to 960 bytes (26.61% smaller via 174 compressed 16-bit instructions and 153 32-bit instructions) and executed 1,512 commits in 1,470 cycles (1.029 IPC, 325 mixed-width dual-issue cycles, 0 mismatches).

For comparison, Two Sigma FROST (`24581ed6`) is a full RV64GCBV 2-wide out-of-order core booting Debian 13 at 5.57 CoreMark/MHz, and Berkeley BOOM (`53cf7ac2`) consumes roughly 62,000 LUTs. Aether-RV64 trades floating-point and full Linux boot parity for a much smaller 11,785-LUT footprint and 1-cycle hardware task dispatch.

On identical Yosys `xcup` synthesis (L4), Aether's 512-bit packet parser (509 LUTs) and flow classifier (850 LUTs) total 1,359 LUTs, compared to 2,179 LUTs for Corundum's (`1ca0151b`) standalone `rx_hash.v` (1,768 LUTs) and `rx_checksum.v` (411 LUTs). In the memory subsystem, one 16-entry lane of `aether_tlb.sv` uses 1,605 LUTs and 1,316 FFs (including `pd_id` tagging and 1-cycle `IOTINVAL_PD`), compared to 1,192 LUTs and 807 FFs for `riscv-iommu-zero`'s (`18ad30a7`) `rv_iommu_iotlb_sv39x4.sv`.

### FPGA resource usage and real Post-P&R timing

Every subsystem was synthesized to Xilinx UltraScale+ (`xcup`, L4), and 11 representative modules spanning all six subsystems plus the accelerators were placed, routed, and statically timed on a 40nm Lattice ECP5-85F (`nextpnr-ecp5 --out-of-context`, L5).

| Subsystem or module | L4 `xcup` LUT6 | L4 FFs | L4 LUTRAM / DSP | L5 40nm ECP5 routed Fmax |
| --- | --- | --- | --- | --- |
| Aether-RV64 (`DUAL=1`, RV64IMAC) | 11,785 | 4,461 | 130 LUTRAM, 16 DSP | `aether_bpu`: 113.3 MHz (72 FF) |
| Aether-NIC (IPv4/IPv6 + RoCEv2/TCP) | 3,086 | 3,500 | 4 LUTRAM | `aether_pkt_parser`: 185.6 MHz (3 lvls) |
| Aether-Sched (32 tasks, 6 lanes) | 11,238 | 2,089 | 114 LUTRAM | `aether_dep_matrix` (`N=16`): 77.7 MHz |
| Aether-Hyp (4 vFPGA slots, 16 tenants) | 1,672 | 2,119 | - | `aether_pr_decoupler`: 215.8 MHz; `firewall`: 89.8 MHz |
| Aether-Store (NVMe + 512b SQL + KV) | 2,018 | 1,820 | 132 LUTRAM | `aether_sql_filter`: 190.2 MHz (3 lvls) |
| Aether-MMU (4-lane Sv39 + PTW + QoS) | 6,687 | 6,154 | - | `aether_tlb` (16-ent): 138.6 MHz |
| Three built-in accelerators | 725 | 955 | 4 DSP | `crypto`: 194.0 MHz; `fin`: 139.9 MHz |
| Total AETHER soft platform shell | 37,211 | 21,098 | 380 LUTRAM, 20 DSP | 11/12 L5 P&R runs closed cleanly |

The early M13 build used 78,696 LUTs and 43,142 FFs. Applying reset-free distributed RAM inference across the register file, BPU, scheduler descriptor store, and storage KV table cut total shell area by 52.7% in LUTs and 51.1% in flip-flops. Closed-loop `nextpnr-ecp5` static timing analysis also pushed `aether_dep_matrix` from 43.3 MHz (26 LUT4 levels) to 77.7 MHz (12 levels, +79.5%) and pushed `aether_bpu` from 76.9 MHz and 6,216 FFs to 113.3 MHz and 72 FFs (+47.3% Fmax, 98.8% fewer FFs).

**The catch on fabric headroom is that 1.45% soft-shell LUT usage (37,211 of an Alveo V80's 2,574,000 LUTs) does not mean 98.55% of the chip is available to tenants.** On a real Versal board, static hard-IP shell logic (HBM2e NoC, DCMAC glue, CPM5 PCIe), Dynamic Function eXchange (DFX) pblock alignment, and practical 75 to 80% routable density ceilings leave roughly 70 to 80% usable tenant fabric.

Our analytical power model (`aether_power_model.py`, L1/L4, not a board wattmeter) estimates 1.15 W of soft-shell dynamic power at 400 MHz and 48.15 W for a full Alveo V80 board once fixed HBM2e, 200G transceiver, PCIe, and Versal static leakage (47.0 W) are included.

## Verification, formal proofs, and security boundaries

All 45 SystemVerilog files across `rtl/`, `accelerators/`, and `boards/v80/` elaborate with zero errors and zero warnings under `slang 12.0`.

Eight SymbiYosys + Z3 k-induction formal proofs pass (`make formal`):

- `dep_matrix.sby` proves no task enters `READY` or `RUNNING` while any dependency bit remains set.
- `hyp_firewall.sby` proves inactive, out-of-bounds, unauthorized, or zero-quota requests never cross downstream.
- `pr_decoupler.sby` proves hardware `pd_id` stamping cannot be spoofed and no valid signal escapes whenever `state != SLOT_ACTIVE`.
- `tlb_inval.sby` proves strict `pd_id` isolation, permission soundness, and zero stale hits after `IOTINVAL_PD`.
- `skid_buf.sby`, `sync_fifo.sby`, `qos_arbiter.sby`, and `credit_link.sby` prove flow-control invariants, one-hot grants, and credit conservation.

Twelve Verilator + `cocotb` suites pass (`make test`), along with all flagship end-to-end demonstrations (`make demos`) and the C++23 SDK and Rust hypervisor control plane tests (`make sw`). CPU differential verification against our golden simulator (`rv64_golden.py`) covers RV64IMA+Zicsr+M-mode traps, a 4,885-instruction randomized fuzzer (which caught a real IEEE-1800 signed/unsigned ternary shift bug in `aether_alu.sv`), and real compiled Rust binaries in both uncompressed RV64IMA and compressed RV64IMAC.

**Formal proofs only cover logical isolation, not physical FPGA side channels.** They guarantee protection against DMA bypasses, spoofed tenant IDs, and stale state across reconfiguration. They do not protect against power, thermal, voltage-droop, or ring-oscillator crosstalk from arbitrary untrusted bitstreams, or against shared-bandwidth timing channels in HBM and network queues. Defending against untrusted raw RTL on a cloud FPGA still requires static bitstream DRC checkers and vendor bitstream signing (such as Versal PLM AES-GCM/RSA-4096).

## Remaining limitations

Everything achievable with open-source RTL simulation, formal verification, synthesis, and ECP5 place-and-route is complete and passing. Three real boundaries remain:

1. Physical AMD Alveo V80 and Vivado validation (Evidence Level 6) has not been executed. Full Versal VP1552 place-and-route, SLR crossing closure, real DFX `.pdi` partial bitstreams, live 200G QSFP56 optics, physical HBM2e and NVMe SSD transfers, and physical wattmeter power all require a Vivado license and an Alveo V80 board (`boards/v80/build_v80.tcl`). Full `aether_cpu_top` also hit the 150-second single-core timeout in `nextpnr-ecp5` on the 40nm ECP5 target.
2. `Aether-RV64` executes bare-metal and compiled Rust RV64IMAC code bit-exact, but does not yet include `F`/`D` floating-point, coherent L1 caches, or OpenSBI/PLIC/CLINT peripherals needed to boot a full SMP Linux 6.x kernel.
3. `Aether-NIC` handles wire-speed IPv4, IPv6, RFC 1071 checksums, flow steering, QoS, and 16-flow RoCEv2/TCP sequence tracking, not a full stateful TCP offload engine (TOE) or TLS/QUIC encryption.

## Reproducing everything locally

The repository runs on macOS or Linux using open-source EDA tools (`slang 12.0`, `verilator 5.053`, `cocotb 2.1`, `yosys 0.69`, `nextpnr-ecp5`, `sby` + `z3 4.15.5`, OCaml/Hardcaml `v0.17.0`, `clang++` C++23, and `rustc` with target `riscv64imac-unknown-none-elf`).

```bash
make models                                      # C++23 analytical ceilings (L1)
python3 benchmarks/models/aether_power_model.py  # Analytical power model (L1/L4)
make lint                                        # Slang SV-2023 static lint across all 45 SV files
make formal                                      # 8/8 SymbiYosys + Z3 k-induction proofs
make test                                        # 12/12 Verilator + cocotb suites
make demos                                       # Flagship end-to-end demonstrations A-G
make sw                                          # C++23 SDK and Rust hypervisor control plane tests
make synth                                       # Yosys Xilinx UltraScale+ synthesis (L4)
python3 synthesis/scripts/synth_competitors.py   # Corundum and riscv-iommu-zero xcup synth (L4)
python3 synthesis/scripts/pnr_ecp5.py            # Real nextpnr-ecp5 Post-P&R STA (L5)
```

## Appendix

Every summary above is backed by detailed specifications, logs, and raw JSON outputs in `results/`:

- [GUIDE.md](GUIDE.md) maps milestones `M01` through `M23` commit by commit so you can rebuild the platform from scratch.
- [SPEC.md](SPEC.md) defines the formal subsystem specifications and interface contracts.
- [ARCHITECTURE.md](ARCHITECTURE.md) covers SoC datapaths, clocking, and the standardized accelerator contract.
- [PERFORMANCE_MODELS.md](PERFORMANCE_MODELS.md) derives the analytical ceilings, Roofline bounds, and queueing equations.
- [BENCHMARKS.md](BENCHMARKS.md) holds the full evidence-classified scorecard, 10k-cycle tail-latency histograms, power breakdown, and competitor baselines.
- [VERIFICATION.md](VERIFICATION.md) documents the lint, formal proofs, differential fuzzing, DPR tests, and 10k-cycle stress suite.
- [SECURITY.md](SECURITY.md) details the multi-tenant threat model, formally proved properties, and physical side-channel boundaries.
- [RESOURCE_UTILIZATION.md](RESOURCE_UTILIZATION.md) lists full `xcup` cell counts, competitor synthesis numbers, and `nextpnr-ecp5` routed Fmax tables.
- [PHYSICAL_DESIGN.md](PHYSICAL_DESIGN.md) explains Alveo V80 SLR floorplanning, usable headroom limits, protocol bridges, and the Vivado Tcl flow.
- [EXPERIMENTS.md](EXPERIMENTS.md) records the engineering experiment log (`EXP-001` through `EXP-010`), including hypotheses, measurements, and retain/reject decisions.
- [REFERENCES.md](REFERENCES.md) pins all 19 open-source competitor repositories to exact git SHAs (`baselines/manifest.json`).
- [LIMITATIONS.md](LIMITATIONS.md) gives a complete accounting of simulation vs physical hardware gaps.
- [REPRODUCIBILITY.md](REPRODUCIBILITY.md) records exact toolchain versions, seeds, and reproduction steps.
- [ROADMAP.md](ROADMAP.md) and [STATUS.md](STATUS.md) track completed milestones and the remaining Alveo V80 bring-up work.
