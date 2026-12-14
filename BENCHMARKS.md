# System-Wide Benchmark Scorecard (`BENCHMARKS.md`)

All metrics strictly declare their **Measurement Evidence Level**:
- **L1**: Analytical estimate (`make models` → `results/models/analytical_ceilings.json`)
- **L3**: Cycle-accurate Verilator 5.053 + cocotb 2.1 RTL simulation (`make test`, `make demos` → `results/sim/*.json`)
- **L4**: Yosys 0.69+190 Xilinx UltraScale+ (`synth_xilinx -family xcup -noiopad`) post-synthesis (`results/synth/xcup_platform_consolidated.json`)
- **L5/L6**: Post-place-and-route / Physical Alveo V80 hardware (not yet executed locally; Vivado/V80 scripts in `boards/v80/`)

---

## 1. Subsystem Scorecard (Verified L3 Simulation + L4 Synthesis)

| Subsystem | Measured Metric (L3 RTL Sim) | Target Clock Basis | Xilinx `xcup` Area (L4) | Host CPU Cycles (Steady State) | Primary Competitor Context |
|---|---|---:|---:|---:|---|
| **A: Aether-RV64** (`DUAL_ISSUE=1`) | **1.668 IPC** (+66.8% vs 1-wide scalar 1.000 IPC); 1-cyc `X_AETHER` submit; zero-stall store-fwd | 400 MHz | **14,571 LUT**, 10,587 FF, 40 LUTRAM, 16 DSP | N/A (is local CPU) | FROST (`24581ed6`): 2-wide OoO RV64GCBV, 5.57 CoreMark/MHz (published README); BOOM: ~62k LUTs |
| **B: Aether-NIC** | **200.0 Gbps** zero-bubble 64B burst (128/128 cyc); **3 cyc (7.68 ns)** direct `Net2Sched`; ACL & csum drops verified | 390.625 MHz | **2,760 LUT**, 3,354 FF, 195 CARRY8 | **0** | Corundum (`1ca0151b`): standalone `rx_hash.v` alone = **1,768 LUT** (L4 same flow); host-DMA centric |
| **C: Aether-Sched** | **1 cyc (2.5 ns)** ready dispatch; **3 cyc (7.5 ns)** null launch-and-return; **1 cyc** O(1) DAG wakeup; 6 parallel lanes (**2.4 Gdec/s**) | 400 MHz | **45,287 LUT**, 9,705 FF *(BRAM opt path → ~3k LUT)* | **0** | Host PCIe/Coyote queue dispatch: ~1.5–10 µs (~200–1,000× slower than 7.5 ns on-chip!) |
| **D: Aether-Hyp** | **0 cyc** added latency on authorized transfers; 2/2 adversarial attacks blocked in 1 cyc; 8-cyc logical PR teardown + zeroize + `IOTINVAL_PD`; 16/20 IRQ flood throttled | 400 MHz | **1,672 LUT**, 2,119 FF, 65 CARRY8 | **0** | Coyote v2 (`4f140fcf`): host-managed vFPGA shell; AETHER adds inline unforgeable `pd_id` + formal firewall |
| **E: Aether-Store** | **1 cyc (2.5 ns)** NVMe SQE build overhead (separated from 41-cyc modeled SSD media); **25.6 GB/s** inline 512b SQL filter (**17.96×** row reduction at 5.57% selectivity); isolated KV | 400 MHz | **6,994 LUT**, 10,268 FF, 191 CARRY8 | **0** | SPDK / Linux NVMe / `io_uring`: moves 100% of raw rows across PCIe + host DRAM |
| **F: Aether-MMU** | **1 cyc (2.5 ns)** TLB hit across **4 parallel lanes** (**1.6 Gtrans/s**); 8-cyc 3-lvl 4K PTW, 6-cyc 2-lvl 2M megapage PTW; RO fault & zero-stale `IOTINVAL_PD` | 400 MHz | **6,687 LUT**, 6,154 FF, 74 CARRY8 | **0** | RISC-V IOMMU Zero (`18ad30a7`) / Coyote MMU (host-populated TLB misses) |

---

## 2. Flagship End-to-End Demonstrations (Unified `aether_soc_top` — L3 Evidence)

Source: `results/sim/flagship_demos_a_to_g.json` (`make demos`).

| Demo | Workload Pipeline | Measured End-to-End Result (L3) | Host CPU Instructions | Host Memory Copies |
|---|---|---|---:|---:|
| **Demo A** | Autonomous Net→Accel RPC (`Eth RX → NIC → Sched → VecMAC → NIC TX`) | **7 cycles (17.5 ns @ 400 MHz)** wire-to-wire; exact result `52` | **0** | **0** |
| **Demo E** | Financial Market-Data Tick-to-Trade (`UDP 0xAE01 → OrderBook → BUY TX`) | **5 cycles (12.5 ns @ 400 MHz)** wire-to-wire; exact order `0xb10301f4000003d9` | **0** | **0** |
| **Demo C** | Computational Storage SQL Server (`UDP 0xAE02 → NVMe → Inline Filter → TX`) | 512 rows scanned → **56 matches** returned on wire (**9.14×** traffic reduction) | **0** | **0** |
| **Demo D** | Multi-Tenant FPGA Cloud (`Slot 0 CPU` + `Slot 1 Tenant` + spoof attack) | Authorized Tenant 1 passed; spoofed cross-tenant DMA blocked in **1 cycle** | **0** | **0** |
| **Demo B/F/G** | Autonomous RV64 Control Plane + Crypto DAG via `X_AETHER` | 1-cycle `aether.submit` + zero-polling `aether.wait` → digest `0xf38c63b6cb29547d`, `cap=0xff` | **0** (external) | **0** |

---

## 3. Iso-Resource vs Iso-Feature Comparison Notes

- **Iso-Resource (CPU EXP-002)**: Moving `Aether-RV64` from 1-wide scalar (`12,974 LUT, 1.000 IPC`) to 2-wide dual-issue (`14,571 LUT, 1.668 IPC`) costs only **+12.3% LUTs** while yielding **+66.8% IPC** — a **+48.5% gain in IPC per LUT** (`0.771 → 1.145 IPC/10kLUT`).
- **Iso-Feature Honesty (vs. FROST & Coyote)**: Two Sigma FROST implements full RV64GCBV (including FPU + RVV 256 + full coherent DDR caches booting Debian 13 at 5.57 CoreMark/MHz); Coyote v2 includes validated Xilinx 100G CMAC/QDMA host drivers on U55C/U280/V80. AETHER's initial release proves the complete 6-subsystem host-independent architecture at L3/L4 and leaves physical Vivado V80 bitstreams and RV64F/D+Linux full-system boot for Phase 6–7 (documented honestly in [LIMITATIONS.md](LIMITATIONS.md)).
