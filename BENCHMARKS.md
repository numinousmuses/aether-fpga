# System-Wide Benchmark Scorecard (`BENCHMARKS.md`)

All metrics strictly declare their **Measurement Evidence Level**:
- **L1**: Analytical estimate (`make models` → `results/models/analytical_ceilings.json`, `results/models/power_energy_model.json`)
- **L3**: Cycle-accurate Verilator 5.053 + cocotb 2.1 RTL simulation (`make test`, `make demos` → `results/sim/*.json`). *Nanosecond values are cycle counts converted at an assumed 400 MHz Versal clock — NOT physically probed FPGA silicon.*
- **L4**: Yosys 0.69+190 Xilinx UltraScale+ (`synth_xilinx -family xcup -noiopad`) post-synthesis (`results/synth/xcup_platform_consolidated.json`, `results/synth/competitor_xcup_comparison.json`)
- **L5**: Real Post-Place-and-Route STA via `nextpnr-ecp5` on 40nm Lattice ECP5-85F (`results/synth/ecp5_pnr_level5.json`)
- **L6**: Physical Hardware — local host CPU software dispatch baselines measured directly on Apple M5 Pro (`results/benchmarks/host_dispatch_bench.json`). Physical AMD Alveo V80 + Vivado deployment requires external hardware/license (`boards/v80/build_v80.tcl`).

---

## 1. Subsystem Scorecard (Verified L3 Simulation + L4 `xcup` + L5 `ecp5`)

| Subsystem | Measured Metric (L3 RTL Sim) | Xilinx `xcup` Area (L4) | Real ECP5-85F Routed Fmax (L5) | Steady-State Host CPU Cycles | Primary Competitor Context |
|---|---|---:|---:|---:|---|
| **A: Aether-RV64** (`DUAL_ISSUE=1`, RV64IMAC) | **1.668 IPC** ALU kernel; **1.029 IPC** native `rustc` RVC CoreMark-style (-26.6% code size, 1,512 commits); **4,885-insn** diff fuzz 0 mismatches | **11,785 LUT**, **4,461 FF**, **130 LUTRAM**, 16 DSP | `aether_bpu`: **113.3 MHz** (-98.8% FF) | N/A (is local CPU) | FROST (`24581ed6`): 2-wide OoO RV64GCBV, 5.57 CM/MHz; BOOM: ~62k LUTs |
| **B: Aether-NIC** | **200.0 Gbps** zero-bubble 64B burst; **3 cyc (7.68 ns)** `Net2Sched`; IPv6 + RFC 1071 TX csum + RoCEv2/TCP tracker + async DCMAC CDC | **3,086 LUT**, 3,500 FF, 245 CARRY8, 4 LUTRAM | `pkt_parser` (IPv4+IPv6): **185.6 MHz** (3 lvls) | **0** | Corundum (`1ca0151b`): `rx_hash` (1,768) + `rx_checksum` (411) = **2,179 LUT** vs Aether parser+classifier **1,359 LUT** (same L4 flow) |
| **C: Aether-Sched** | **1 cyc (2.5 ns)** ready dispatch; **3 cyc (7.5 ns)** null launch-and-return; 6 parallel lanes (**2.4 Gdec/s** @ 400 MHz) | **11,238 LUT**, 2,089 FF, **114 LUTRAM** (-75.2% opt!) | `dep_matrix` (`N=16`): **77.7 MHz** (+79.5% opt!) | **0** | Host C++23 lock-free SPSC (L6): **125 ns p50 / 250 ns p99**; OS condvar (L6): **3.96 µs p50 / 37.4 µs p99** (before PCIe!) |
| **D: Aether-Hyp** | **0 cyc** authorized overhead; **425/425** attacks blocked in 1 cyc; live DPR persona swap + in-flight drain + secret scrub | **1,672 LUT**, 2,119 FF, 65 CARRY8 | `pr_decoupler`: **215.8 MHz**; `firewall`: **89.8 MHz** | **0** | Coyote v2 (`4f140fcf`): host-managed vFPGA shell; AETHER adds formally proven unforgeable `pd_id` + firewall + DPR zeroize |
| **E: Aether-Store** | **1 cyc (2.5 ns)** NVMe SQE build (vs 41-cyc modeled SSD media); **25.6 GB/s** 512b SQL filter (**17.96×** reduction); PCIe P2P bridge verified | **2,018 LUT**, 1,820 FF, **132 LUTRAM** (-71.1% opt!) | `sql_filter` (512b): **190.2 MHz** (3 lvls) | **0** | SPDK / Linux NVMe / `io_uring`: moves 100% of raw rows across PCIe + host DRAM |
| **F: Aether-MMU** | **1 cyc (2.5 ns)** TLB hit across **4 parallel lanes** (**1.6 Gtrans/s**); 8-cyc 4K / 6-cyc 2M PTW; zero-stale `IOTINVAL_PD`; AXI4 HBM bridge verified | **6,687 LUT**, 6,154 FF, 74 CARRY8 | `aether_tlb` (16-ent): **138.6 MHz** | **0** | `riscv-iommu-zero` (`18ad30a7`) `iotlb`: **1,192 LUT** vs Aether `tlb` **1,605 LUT** (same L4 flow; +`pd_id` + `IOTINVAL_PD`) |

---

## 2. Full-SoC 10,000-Cycle Stress & Statistical Tail Latency (L3 Evidence)

Source: [results/sim/soc_stress_tail_latency.json](results/sim/soc_stress_tail_latency.json) (`verification/integration/test_soc_stress_deadlock.py`).  
Workload: 10,000 consecutive cycles with concurrent AI RPC + Financial Tick-to-Trade + malformed Ethernet frames + 20% randomized TX backpressure + 25% HBM backpressure + adversarial Tenant 1 spoofing attacks + continuous RV64 `X_AETHER` Crypto task loops:
- **Integrity**: `0` deadlocks, `0` packet loss (`409/409` valid packets verified, `86` malformed dropped), `0` security leaks (`425/425` adversarial spoofing attacks blocked), `1,089` concurrent CPU `X_AETHER` loops (`1,499` tasks dispatched).

| Datapath (Under 20% Randomized TX Backpressure) | Count | Min | Median (p50) | Mean | p95 | p99 | p99.9 | Max | Jitter (p99−p50) | p50 / p99 @ 400 MHz Sim |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **Financial Tick-to-Trade** (`Eth → NIC → Sched → OrderBook → TX`) | 156 | 6 cyc | **6.0 cyc** | 6.23 cyc | 7.0 cyc | **8.0 cyc** | 8.85 cyc | 9 cyc | **2.0 cyc** | **15.0 ns / 20.0 ns** |
| **AI Vector MAC RPC** (`Eth → NIC → Sched → VecMAC → TX`) | 253 | 9 cyc | **9.0 cyc** | 9.28 cyc | 11.0 cyc | **11.0 cyc** | 11.75 cyc | 12 cyc | **2.0 cyc** | **22.5 ns / 27.5 ns** |
| **Host CPU Lock-Free SPSC Polling Baseline** (L6 Apple M5 Pro) | 50,000 | 41 ns | **125.0 ns** | 355.3 ns | 250.0 ns | **250.0 ns** | 583.0 ns | 4.40 ms | **125.0 ns** | *Real host CPU wall-clock* |
| **Host CPU OS Condvar Wakeup Baseline** (L6 Apple M5 Pro) | 5,000 | 2.92 µs | **3.96 µs** | 8.09 µs | 7.29 µs | **37.43 µs** | 1.23 ms | 2.58 ms | **33.47 µs** | *Real host CPU wall-clock* |

---

## 3. Flagship End-to-End Demonstrations (Unified `aether_soc_top` — L3 Evidence)

Source: [results/sim/flagship_demos_a_to_g.json](results/sim/flagship_demos_a_to_g.json) (`make demos`).

| Demo | Workload Pipeline | Measured End-to-End Result (L3, Unloaded) | External Host CPU Insns | Host Mem Copies |
|---|---|---|---:|---:|
| **Demo A** | Autonomous Net→Accel RPC (`Eth RX → NIC → Sched → VecMAC → NIC TX`) | **8 cycles (20.0 ns @ 400 MHz)**; exact result `52` | **0** | **0** |
| **Demo E** | Financial Market-Data Tick-to-Trade (`UDP 0xAE01 → OrderBook → BUY TX`) | **5 cycles (12.5 ns @ 400 MHz)**; exact order `0xb10301f4000003d9` | **0** | **0** |
| **Demo C** | Computational Storage SQL Server (`UDP 0xAE02 → NVMe → Inline Filter → TX`) | 512 rows scanned → **56 matches** returned on wire (**9.14×** traffic reduction) | **0** | **0** |
| **Demo D** | Multi-Tenant FPGA Cloud (`Slot 0 CPU` + `Slot 1 Tenant` + spoof attack) | Authorized Tenant 1 passed; spoofed cross-tenant DMA blocked in **1 cycle** | **0** | **0** |
| **Demo B/F/G** | Autonomous RV64 Control Plane + Crypto DAG via `X_AETHER` | 1-cycle `aether.submit` + zero-polling `aether.wait` → digest `0xf38c63b6cb29547d`, `cap=0xff` | **0** | **0** |

---

## 4. Analytical Power & Energy Efficiency Model (L1/L4 Evidence — NOT L6 Wattmeter)

Source: [results/models/power_energy_model.json](results/models/power_energy_model.json) (`benchmarks/models/aether_power_model.py`, 7nm Versal XPE-class switching coefficients applied to measured L4 `xcup` cell counts):
- **AETHER Soft Platform Shell Dynamic Power @ 400 MHz** (all 6 subsystems + 3 accelerators = 37,211 LUTs, 21,098 FFs, 380 LUTRAMs, 20 DSPs): **1.15 W**
- **Fixed Alveo V80 Hard IP & Static Budget** (VP1552 leakage 14.0 W + 200G DCMAC 12.0 W + 32 GB HBM2e 16.5 W + CPM5 PCIe Gen5 4.5 W): **47.00 W**
- **Total Estimated Alveo V80 Platform Power**: **48.15 W** → **240.8 nJ / autonomous RPC** at 200 Mpps vs **14,666.7 nJ / RPC** for a 220 W conventional host+DPDK server (~**60.9×** energy reduction).

---

## 5. Iso-Resource vs. Iso-Feature Honesty Notes

- **Iso-Resource (CPU EXP-002)**: Moving `Aether-RV64` from 1-wide scalar (`12,974 LUT, 1.000 IPC`) to 2-wide dual-issue (`14,571 LUT, 1.668 IPC`) costs **+12.3% LUTs** for **+66.8% IPC** (**+48.5% IPC/LUT**).
- **Iso-Feature Honesty (vs. FROST & Coyote)**: Two Sigma FROST implements full RV64GCBV booting Debian 13 at 5.57 CoreMark/MHz; Coyote v2 ships validated Xilinx 100G CMAC/QDMA hardware bitstreams on U55C/U280/V80. AETHER proves the unified 6-subsystem host-independent hardware OS architecture at L1/L3/L4/L5 locally, with physical Vivado Alveo V80 closure and full Linux kernel boot clearly scoped in [LIMITATIONS.md](LIMITATIONS.md).
