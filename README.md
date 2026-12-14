# AETHER: A Hardware-Native Operating Architecture for Autonomous FPGA Computing

**AETHER** moves core operating-system and infrastructure responsibilities — scheduling, networking, address translation, multi-tenant isolation, and computational storage — directly into reconfigurable hardware, turning the FPGA into an **autonomous computing platform** rather than a host-managed peripheral accelerator.

Its primary contribution is not six isolated IP blocks, but their **integration into a single host-independent hardware operating architecture** where steady-state network-to-compute, storage-to-network, and multi-accelerator DAG pipelines execute with **zero external host CPU instructions**.

```mermaid
flowchart LR
    ETH["200G/400G Ethernet<br/>(v80_dcmac_adapter)"] <--> NIC["B: Aether-NIC<br/>512b IPv4/IPv6 + RoCEv2/TCP + Net2Sched"]
    NIC -->|"Direct Task Desc (3 cyc)"| SCHED["C: Aether-Sched<br/>Hardware DAG + 6 Lanes"]
    CPU["A: Aether-RV64<br/>Dual-Issue RV64IMAC + X_AETHER"] -->|"1-cyc aether.submit"| SCHED
    SCHED -->|"Multi-Lane Dispatch"| ACC["Accelerators & DPR vFPGA<br/>AI VecMAC | Crypto | FinTick"]
    SCHED --> STORE["E: Aether-Store<br/>NVMe P2P + 512b SQL Filter + KV"]
    STORE <--> SSD["NVMe SSDs<br/>(v80_pcie_nvme_p2p_bridge)"]
    STORE -->|"Filtered Stream"| NIC
    ACC -->|"Zero-Copy Reply"| NIC
    CPU & ACC & STORE --> HYP["D: Aether-Hyp<br/>Unforgeable pd_id + 1-cyc Firewall"]
    HYP --> MMU["F: Aether-MMU<br/>4-Lane Sv39 TLB + PTW + QoS"]
    MMU <--> HBM["HBM2e / DDR<br/>(v80_hbm_axi4_bridge)"]
```

> **Evidence-Level Discipline**: Every number below is strictly tagged — **L1** Analytical, **L3** Verilator 5.053 + cocotb 2.1 cycle-accurate RTL simulation *(ns converted at assumed 400 MHz Versal clock, not probed silicon)*, **L4** Yosys 0.69 Xilinx UltraScale+ (`xcup`) post-synthesis, **L5** `nextpnr-ecp5` real Post-Place-and-Route STA (40nm Lattice ECP5-85F), **L6** physical hardware *(host dispatch baselines measured on Apple Silicon; physical Alveo V80 + Vivado requires external hardware/license)*.

---

## 1. Architecture & FPGA-Native Design Philosophy

Conventional PCIe-attached FPGA systems route every packet, storage read, task launch, and page miss through host DRAM and a host CPU (`1.5–12 µs` overhead + redundant PCIe copies). AETHER inverts this hierarchy into **six independently verifiable subsystems** plus a unified SoC, designed specifically around FPGA LUT6, BRAM/LUTRAM, DSP, and routing physics rather than ASIC textbook templates:

| ID | Subsystem | Conventional Equivalent | Primary RTL | FPGA-Native Design Choice |
|---|---|---|---|---|
| **A** | **Aether-RV64** | Application CPU | `rtl/cpu/` | Dual-issue **RV64IMAC** (mixed 16b/32b dual-issue + RVC expander) + `X_AETHER` 1-cyc dispatch; LVT 4R2W LUTRAM register file & reset-free LUTRAM BPU |
| **B** | **Aether-NIC** | SmartNIC / Net Stack | `rtl/smartnic/` | 512-bit cut-through 200G datapath; single-beat **IPv4 + IPv6** parser, RFC 1071 RX/TX checksums, 16-entry LUTRAM **RoCEv2 PSN / TCP SEQ** tracker, zero-host `Net2Sched` |
| **C** | **Aether-Sched** | OS Task Scheduler | `rtl/scheduler/` | Hardware DAG engine with O(1) bitmask dependency wakeup, carry-chain `v & (~v+1)` free-slot isolation, split-metadata LUTRAM descriptor store, 6 parallel dispatch lanes |
| **D** | **Aether-Hyp** | Fabric Hypervisor | `rtl/hypervisor/` | Unforgeable shell-stamped `pd_id`, 1-cycle capability/range/quota firewall, live DPR decoupler + in-flight drain + secret zeroization, IRQ flood limiter, Rust control plane |
| **E** | **Aether-Store** | Computational Storage | `rtl/storage/` | Autonomous NVMe 2.0 SQ/CQ/PRP controller + wire-speed 512-bit inline SQL predicate filter + reset-free LUTRAM KV index + direct storage-to-network bypass |
| **F** | **Aether-MMU** | MMU / IOMMU | `rtl/memory/` | 4-lane Sv39 L1 TLB (1-cycle hit, 4K/2M/1G), autonomous 3-level hardware PTW, zero-stale `IOTINVAL_PD`, WDRR QoS memory arbiter |
| **SoC** | **Aether-SoC** | Integrated Computer | `rtl/soc/` + `boards/v80/` | Unified autonomous SoC + AI/Crypto/Financial accelerators + verified AMBA AXI4 HBM, async dual-clock 200G DCMAC CDC, and PCIe Gen5 NVMe P2P bridges |

**Clocking & Interconnect**: `clk_core` (400 MHz target) keeps CPU, Scheduler, Hypervisor, MMU, and Accelerators synchronous for single-digit-cycle launch-and-return; `clk_net` (390.625 MHz for 200G @ 512b) crosses via Gray-code `aether_cdc_fifo`; split topology uses a lightweight control crossbar plus direct 512-bit point-to-point streaming links separated by zero-bubble `aether_skid_buf` timing cuts.

---

## 2. Benchmarks, 10,000-Cycle Stress & Competitor Comparisons

### End-to-End Autonomous Pipelines & 10,000-Cycle Stress (L3, `aether_soc_top`)
Under **10,000 consecutive cycles** of simultaneous AI RPC + Financial Tick-to-Trade + malformed Ethernet frames + **20% randomized TX backpressure** + **25% HBM backpressure** + continuous adversarial Tenant 1 spoofing attacks + concurrent RV64 `X_AETHER` Crypto task loops:
- **Zero failures**: `0` deadlocks, `0` packet loss (`409/409` verified + `86` malformed dropped), `0` security leaks (`425/425` spoofing attacks blocked), `1,089` concurrent CPU `X_AETHER` loops (`1,499` tasks dispatched).

| Workload / Baseline | Evidence | Unloaded | Sustained p50 | Sustained p99 | p99.9 | External Host CPU Insns |
|---|---|---:|---:|---:|---:|---:|
| **Financial Tick-to-Trade** (`Eth → NIC → Sched → OrderBook → TX`) | L3 (@400 MHz sim) | 5 cyc (12.5 ns) | **6.0 cyc (15.0 ns)** | **8.0 cyc (20.0 ns)** | 8.85 cyc (22.1 ns) | **0** |
| **Autonomous AI Vector MAC RPC** (`Eth → NIC → Sched → VecMAC → TX`) | L3 (@400 MHz sim) | 8 cyc (20.0 ns) | **9.0 cyc (22.5 ns)** | **11.0 cyc (27.5 ns)** | 11.75 cyc (29.4 ns) | **0** |
| **Comp. Storage SQL Server** (`Eth → NVMe → 512b SQL Filter → TX`) | L3 | 512 rows → 56 matches (**9.14×–17.96×** traffic cut) | — | — | — | **0** |
| **Host C++23 Lock-Free SPSC Polling Dispatch** (same-die) | **L6** (Apple M5 Pro) | 41 ns min | **125.0 ns** | **250.0 ns** | 583.0 ns | 100% polling core |
| **Host C++23 OS Condvar Wakeup Dispatch** (same-die) | **L6** (Apple M5 Pro) | 2.92 µs min | **3.96 µs** | **37.43 µs** | 1.23 ms | OS kernel + ctx switch |

### Subsystem Performance & Pinned Competitor Context
- **CPU (`Aether-RV64`)**: **1.668 IPC** (+66.8% vs 1-wide scalar for +12.3% LUTs = **+48.5% IPC/LUT**); native `rustc` RV64IMAC CoreMark-style Rust kernel (CRC-16 + 4-state FSM + 4×4 Matrix MAC) achieves **-26.61% code-size reduction** (`1,308 → 960 B`) and **1.029 IPC** (`1,512` bit-exact commits). *(Comparative context: Two Sigma FROST `24581ed6` boots Debian 13 at 5.57 CoreMark/MHz with full RV64GCBV; BOOM `53cf7ac2` uses ~62k LUTs.)*
- **SmartNIC (`Aether-NIC`)**: **200.0 Gbps** zero-bubble 64B burst (`128/128` cyc), **3-cycle (`7.68 ns`)** `Net2Sched`, wire-speed IPv4 + IPv6, RFC 1071 TX checksum, RoCEv2/TCP OOO tracking. **Apples-to-apples L4 `xcup`**: Aether parser + classifier (**1,359 LUTs**) vs Corundum `1ca0151b` `rx_hash` (1,768) + `rx_checksum` (411) = **2,179 LUTs**.
- **Memory (`Aether-MMU`)**: **1-cycle** TLB hit across **4 parallel lanes** (`1.6 Gtrans/s` @ 400 MHz), 8-cyc 4K / 6-cyc 2M autonomous PTW, zero-stale `IOTINVAL_PD`. **Apples-to-apples L4 `xcup`**: Aether `aether_tlb` (**1,605 LUTs**, +`pd_id` +`IOTINVAL_PD`) vs `riscv-iommu-zero` `18ad30a7` `rv_iommu_iotlb_sv39x4` (**1,192 LUTs**).
- **Power Model (L1/L4 Analytical — NOT L6 Wattmeter)**: `1.15 W` soft shell dynamic power @ 400 MHz + `47.00 W` fixed Alveo V80 hard IP/static budget (HBM2e + 200G DCMAC + CPM5 + VP1552 leakage) = **`48.15 W`** estimated board power (`240.8 nJ/RPC` vs `14,667 nJ/RPC` for a 220 W host+DPDK server).

---

## 3. FPGA Resource Utilization (L4 `xcup`) & Real Post-P&R Timing (L5 `nextpnr-ecp5`)

| Subsystem / Module | L4 Xilinx `xcup` LUT6 | L4 FFs | L4 LUTRAM / DSP | L5 40nm ECP5-85F Routed Fmax | Notes |
|---|---:|---:|---:|---:|---|
| **A: Aether-RV64** (`DUAL=1`, RV64IMAC) | **11,785** | **4,461** | 130 LUTRAM, 16 DSP | `aether_bpu`: **113.3 MHz** (72 FF) | **-57.9% FFs** via LUTRAM BPU |
| **B: Aether-NIC** (IPv4/IPv6 + RoCEv2/TCP) | **3,086** | **3,500** | 4 LUTRAM | `pkt_parser`: **185.6 MHz** (3 lvls) | Dual-stack 512b cut-through |
| **C: Aether-Sched** (32 tasks, 6 lanes) | **11,238** | **2,089** | 114 LUTRAM | `dep_matrix` (`N=16`): **77.7 MHz** | **-75.2% LUTs**, **+79.5% Fmax** |
| **D: Aether-Hyp** (4 vFPGA slots, 16 tenants) | **1,672** | **2,119** | — | `pr_decoupler`: **215.8 MHz**; `firewall`: **89.8 MHz** | 0-cyc authorized overhead |
| **E: Aether-Store** (NVMe + 512b SQL + KV) | **2,018** | **1,820** | 132 LUTRAM | `sql_filter`: **190.2 MHz** (3 lvls) | **-71.1% LUTs / -82.3% FFs** |
| **F: Aether-MMU** (4-lane Sv39 + PTW + QoS) | **6,687** | **6,154** | — | `aether_tlb` (16-ent): **138.6 MHz** | 4K/2M/1G + `pd_id` CAM |
| **3 Domain Accelerators** (AI / Crypto / Fin) | **725** | **955** | 4 DSP | `crypto`: **194.0 MHz**; `fin`: **139.9 MHz** | Attached to Sched lanes 1, 2, 5 |
| **TOTAL AETHER SOFT SHELL** | **37,211** | **21,098** | **380 LUTRAM, 20 DSP** | **11/12 L5 P&R closures PASS** | **-52.7% LUTs / -51.1% FFs** vs M13 |

> **Usable Fabric Headroom Caveat**: `37,211 / 2,574,000` LUTs (`1.45%` of Alveo V80) does **not** mean `98.55%` is usable by tenants. Accounting for Versal static I/O shell glue (HBM2e NoC, DCMAC, CPM5 PCIe), DFX pblock boundaries, and ≤ 75–80% routable density limits, realistic net usable tenant headroom is **~70–80%**.

---

## 4. Verification, Formal Proofs & Security Model

- **Static Lint (`make lint`)**: `slang 12.0` across all 45 SystemVerilog files (`rtl/`, `accelerators/`, `boards/v80/`) — **`0` errors, `0` warnings**.
- **Formal Verification (`make formal` — 8/8 SymbiYosys + Z3 k-induction proofs PASS)**:
  - `dep_matrix.sby` (no premature task execution while `dep_mask != 0`)
  - `hyp_firewall.sby` (zero cross-tenant DMA/capability/quota bypass)
  - `pr_decoupler.sby` (unforgeable `pd_id` stamping + strict boundary clamp whenever `state != SLOT_ACTIVE`)
  - `tlb_inval.sby` (strict `pd_id` isolation + R/W soundness + zero stale translations after `IOTINVAL_PD`)
  - `skid_buf.sby`, `sync_fifo.sby`, `qos_arbiter.sby`, `credit_link.sby` (flow-control, one-hot grant, credit conservation)
- **Simulation & Differential Testing (`make test` 12/12 PASS, `make demos` PASS, `make sw` PASS)**:
  - **CPU**: RV64IMA+Zicsr+ECALL/MRET compliance + **4,885-insn** random differential fuzzer (caught a real IEEE-1800 `ALU_SRA` signed-coercion bug!) + native `rustc` RV64IMAC compressed CoreMark-style benchmark (`0` mismatches).
  - **V80 Protocol Bridges & Live DPR**: AMBA AXI4 HBM stability + `SLVERR` propagation, async dual-clock `390.625 ↔ 400.0 MHz` DCMAC CDC, 8×64b NVMe SQE + BAR0 Doorbell PCIe P2P, and live DPR persona swap with real in-flight draining, `IOTINVAL_PD`, secret zeroization to `0x0`, and forged-bitstream quarantine.
  - **Full-SoC 10k-Cycle Stress**: Caught and fixed 3 real integration bugs (autonomous slot reaper, cross-producer RPC reply leak, unbuffered RPC TX drop under backpressure).
- **Security Threat Model & Non-Claims**: Hardware isolation is formally proven against logical/DMA bypasses and stale state across reconfiguration, **not** against physical side channels (power/EM/thermal/ring-oscillator crosstalk) or untrusted raw bitstreams without vendor DRC/signing (e.g., Versal PLM AES-GCM/RSA-4096).

---

## 5. Key Engineering Experiments (Closed-Loop Optimization Log)

| Exp | Bottleneck / Hypothesis | Fix / Exploration | Verified Result |
|---|---|---|---|
| **EXP-002** | 1-wide scalar vs 2-wide dual-issue CPU DSE | Added LVT 4R2W LUTRAM RF + dual ALU | **+66.8% IPC** (`1.00 → 1.67`) for +12.3% LUTs (**+48.5% IPC/LUT**) |
| **EXP-005** | $O(\log_2 N)$ priority trees in OCaml/Hardcaml | Recursive functional tree generator (`N=8,16,32`) | **13 / 32 / 67 LUTs**, comb. depth **2 / 4 / 5** on `xcup` |
| **EXP-006/007** | Scheduler (`45k LUT`) & Storage KV (`10k FF`) blowup | Split 22b metadata + reset-free LUTRAM arrays | Scheduler **-75.2% LUTs** (`11.2k`), Storage **-71.1% LUTs / -82.3% FFs** |
| **EXP-008** | Hidden integration hazards under backpressure | 10,000-cycle concurrent stress test on `aether_soc_top` | Caught & fixed slot reaper, reply leak, and RPC TX FIFO -> **0 drops/deadlocks** |
| **EXP-009** | Real L5 `nextpnr-ecp5` bottlenecks in `dep_matrix` & `bpu` | Carry-chain `v & (~v+1)` + reset-free BPU LUTRAM | `dep_matrix` **+79.5% Fmax** (`43.3 → 77.7 MHz`), `bpu` **+47.3% Fmax / -98.8% FFs** |
| **EXP-010** | Native RV64C (`Zca`) code-density & dual-issue cost | Dual `aether_rvc_decoder` + straddle fetch | **-26.61% Rust binary size** (`1,308 → 960 B`) for only +981 LUTs |

---

## 6. Honest Scope & Remaining Hardware-Only Limitations

Everything achievable with open-source EDA, formal verification, differential simulation, and real ECP5 Post-P&R is complete (`M01`–`M23`). Remaining boundaries (detailed in [LIMITATIONS.md](LIMITATIONS.md)):
1. **Physical Alveo V80 + AMD Vivado (Evidence Level 6)**: Full Versal VP1552 place-and-route, SLR/DFX `.pdi` bitstreams, live 200G QSFP56 optics, real HBM2e/NVMe SSD throughput, and board wattmeter power require proprietary Vivado and physical Alveo V80 hardware (`boards/v80/build_v80.tcl`).
2. **CPU Linux Kernel Scope**: `Aether-RV64` runs bare-metal and native `rustc` RV64IMAC binaries bit-exact; `F`/`D` floating-point and SMP Linux 6.x boot with coherent caches + OpenSBI/PLIC/CLINT remain staged extensions.
3. **Stateful L4/L7 Offload**: `Aether-NIC` covers wire-speed IPv4/IPv6, RFC 1071 checksums, programmable ACL/steering, QoS, and RoCEv2/TCP sequence tracking, not full stateful TCP reassembly (TOE) or TLS/QUIC.

---

## 7. Quick Start & Reproducibility

**Stack**: SystemVerilog-2023 (`slang 12.0`), OCaml / Hardcaml `v0.17.0`, Python / `cocotb 2.1` + Verilator `5.053`, SymbiYosys + Z3 `4.15.5`, Yosys `0.69` (`xcup` + `ecp5`) + `nextpnr-ecp5`, C++23 (`clang++`), Rust `1.100` (`riscv64imac-unknown-none-elf`), RISC-V Assembly.

```bash
make models                                      # C++23 analytical ceilings (L1)
python3 benchmarks/models/aether_power_model.py  # Analytical XPE-class power model (L1/L4)
make lint                                        # Slang SV-2023 static lint across all 45 SV files
make formal                                      # 8/8 SymbiYosys + Z3 k-induction formal proofs
make test                                        # 12/12 Verilator + cocotb suites (unit, RV64 fuzz/RVC, V80/DPR, 10k stress)
make demos                                       # Flagship End-to-End Demonstrations A–G on aether_soc_top
make sw                                          # C++23 runtime SDK & Rust hypervisor control plane tests
make synth                                       # Yosys Xilinx UltraScale+ (xcup) post-synthesis (L4)
python3 synthesis/scripts/synth_competitors.py   # Apples-to-apples Corundum & riscv-iommu-zero xcup synth (L4)
python3 synthesis/scripts/pnr_ecp5.py            # Real nextpnr-ecp5 Post-Place-and-Route STA (L5)
```

---

## Appendix: Complete Reference Documentation & Curriculum

Every section above is backed by a dedicated, version-controlled technical report and machine-readable JSON artifacts in `results/`:

| Document | Contents |
|---|---|
| [GUIDE.md](GUIDE.md) | Step-by-step rebuild-from-commits teaching guide mapped 1-to-1 to milestones `M01`–`M23` |
| [SPEC.md](SPEC.md) | Formal platform & subsystem architectural specifications and interface contracts |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Unified SoC architecture, datapaths, clocking, and standardized accelerator contract |
| [PERFORMANCE_MODELS.md](PERFORMANCE_MODELS.md) | Analytical ceilings, Roofline models, queuing latency, and V80 resource budgets (L1) |
| [BENCHMARKS.md](BENCHMARKS.md) | Full evidence-classified scorecard (L1–L6), 10k-cycle tail-latency histograms, power model, and competitors |
| [VERIFICATION.md](VERIFICATION.md) | Lint, 8/8 formal proofs, RV64IMAC compliance/fuzz/Rust ELF, V80 bridges/DPR, and 10k stress report |
| [SECURITY.md](SECURITY.md) | Multi-tenant threat model, formally proved isolation properties, and physical side-channel boundaries |
| [RESOURCE_UTILIZATION.md](RESOURCE_UTILIZATION.md) | Full Xilinx `xcup` (L4), apples-to-apples competitor synthesis, and `nextpnr-ecp5` Post-P&R (L5) tables |
| [PHYSICAL_DESIGN.md](PHYSICAL_DESIGN.md) | Alveo V80 SLR floorplanning, usable tenant headroom caveat, V80 protocol bridges, and Vivado Tcl flow |
| [EXPERIMENTS.md](EXPERIMENTS.md) | Structured engineering experiment log (`EXP-001`–`EXP-010`: hypotheses, measurements, decisions) |
| [REFERENCES.md](REFERENCES.md) | 19 exact pinned open-source competitor git SHAs (`baselines/manifest.json`) and literature context |
| [LIMITATIONS.md](LIMITATIONS.md) | Honest accounting of simulation vs physical V80 hardware gaps and scope boundaries |
| [REPRODUCIBILITY.md](REPRODUCIBILITY.md) | Exact tool versions, seeds, and commands to regenerate every result artifact |
| [ROADMAP.md](ROADMAP.md) & [STATUS.md](STATUS.md) | Milestone status across `M01`–`M23` and next physical Alveo V80 bring-up milestone |
