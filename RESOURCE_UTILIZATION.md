# FPGA Resource Utilization & Level 5 Post-P&R Timing (`RESOURCE_UTILIZATION.md`)

**Evidence Level 4 (Post-Synthesis Netlist)**: Yosys `0.69+190` (`read_slang` → `synth_xilinx -family xcup -noiopad`)  
**Evidence Level 5 (Real Post-Place-and-Route STA)**: Yosys `synth_ecp5` → `nextpnr-ecp5 0.11.1` (`LFE5U-85F-8BG381C`, 40nm LUT4, `--out-of-context`)  
**Reference Target Capacity**: AMD Alveo V80 (`xcv80-lsva4737-2MHP-e-S`: `2,574,000` LUTs, `5,148,000` FFs, `3,741` BRAM36, `10,848` DSP58)  
**Machine-Readable Sources**: [xcup_platform_consolidated.json](results/synth/xcup_platform_consolidated.json), [competitor_xcup_comparison.json](results/synth/competitor_xcup_comparison.json), [ecp5_pnr_level5.json](results/synth/ecp5_pnr_level5.json)

---

## 1. Platform Breakdown Across All Six Subsystems & Accelerators (L4 Xilinx `xcup`)

| Module | Top Entity | LUTs | FFs | CARRY8 | LUTRAM | DSP48E2 | % of V80 LUTs | Notes |
|---|---|---:|---:|---:|---:|---:|---:|---|
| **Subsystem A: CPU (Dual-Issue)** | `aether_cpu_top (DUAL=1)` | 14,571 | 10,587 | 525 | **40** | **16** | 0.566% | LVT 4R2W LUTRAM RF |
| *Subsystem A: CPU (1-Wide DSE ref)* | *`aether_cpu_top (DUAL=0)`* | *12,974* | *10,523* | *465* | *20* | *16* | *0.504%* | *Baseline for EXP-002* |
| **Subsystem B: SmartNIC (200G)** | `aether_nic_top` | 2,760 | 3,354 | 195 | 0 | 0 | 0.107% | 512b cut-through + Net2Sched |
| **Subsystem C: Task Scheduler** | `aether_sched_top` | **11,238** | **2,089** | 482 | **114** | 0 | 0.437% | **-75.2% LUTs** (down from 45,287 via EXP-006) |
| **Subsystem D: Fabric Hypervisor** | `aether_hyp_top` | 1,672 | 2,119 | 65 | 0 | 0 | 0.065% | 4 vFPGA slots, 16 tenants |
| **Subsystem E: Comp. Storage** | `aether_store_top` | **2,018** | **1,820** | 191 | **132** | 0 | 0.078% | **-71.1% LUTs / -82.3% FFs** (EXP-007) |
| **Subsystem F: Memory Manager** | `aether_mmu_top` | 6,687 | 6,154 | 74 | 0 | 0 | 0.260% | 4-lane Sv39 TLB + PTW + QoS |
| **Accelerator: AI Vector MAC** | `aether_vec_mac` | 242 | 189 | 36 | 0 | **4** | 0.009% | 4× DSP48E2 MAC |
| **Accelerator: Crypto ARX Hash** | `aether_crypto_hash` | 199 | 142 | 17 | 0 | 0 | 0.008% | ARX digest engine |
| **Accelerator: Financial Tick** | `aether_orderbook_exec` | 284 | 624 | 3 | 0 | 0 | 0.011% | 16-sym limit order book |
| **TOTAL AETHER SOFT SHELL** | **All 6 Subsystems + 3 Accels** | **39,671** | **27,078** | **1,588** | **286** | **20** | **1.541%** | **-49.6% LUTs vs initial 78,696** |

> **Honest Usable-Fabric Caveat**: `1.541%` soft-shell LUT usage does **not** mean `98.459%` of an Alveo V80 is usable by tenant accelerators. After subtracting the Versal static I/O shell (HBM2e NoC NMUs/NSUs, 2× 200G DCMAC hard IP glue, CPM5 PCIe Gen5 bridges), SLR/DFX pblock floorplanning overhead, and ≤ 75–80% routable density limits for 350–400 MHz timing closure, realistic net usable tenant fabric headroom is **~70–80%**.

---

## 2. Apples-to-Apples Competitor Comparison on Identical Yosys `xcup` Flow (L4)

Combinational depth is measured by deleting sequential `FD*`/`RAM*` cells after `stat` prior to `ltp`, giving exact register-to-register LUT+CARRY logic depth (`results/synth/competitor_xcup_comparison.json`):

| Domain | Module | Source Revision | LUT6 | FFs | CARRY8 | True Comb. Depth |
|---|---|---|---:|---:|---:|---:|
| Networking | **Corundum `rx_hash.v`** (competitor) | `corundum@1ca0151b` | 1,768 | 226 | 0 | 6 |
| Networking | **Corundum `rx_checksum.v`** (competitor) | `corundum@1ca0151b` | 411 | 308 | 87 | 14 |
| Networking | **Aether `aether_pkt_parser.sv`** (512b L2–L4/RoCEv2/RPC) | AETHER HEAD | **509** | 703 | 11 | 24 |
| Networking | **Aether `aether_flow_classifier.sv`** (8-rule TCAM + RSS) | AETHER HEAD | **850** | 1,898 | 0 | 12 |
| Memory / IOMMU | **`riscv-iommu-zero` `rv_iommu_iotlb_sv39x4.sv`** (competitor) | `guoren83/riscv-iommu-zero@18ad30a7` | 1,192 | 807 | 0 | 7 |
| Memory / IOMMU | **Aether `aether_tlb.sv`** (16-ent Sv39 4K/2M/1G + `pd_id`) | AETHER HEAD | **1,605** | 1,316 | 1 | 12 |
| Hardcaml Tree | `aether_hc_tree_arb_{8,16,32}` | AETHER Hardcaml v0.17 | 13 / 32 / 67 | 0 | 0 | **2 / 4 / 5** |

---

## 3. Evidence Level 5: Real Post-Place-and-Route Timing Closure (`nextpnr-ecp5` 40nm LUT4)

Measured via `synthesis/scripts/pnr_ecp5.py` (`LFE5U-85F-8BG381C`, `--router router2 --out-of-context`, `results/synth/ecp5_pnr_level5.json`):

| Subsystem | Module | Routed Fmax (40nm ECP5-85F) | Crit. Path (ns) | Logic Lvls | LUT4 | FFs | Engineering Insight |
|---|---|---:|---:|---:|---:|---:|---|
| Common | `aether_skid_buf` | **389.86 MHz** | 2.565 ns | 1 | 72 | 130 | Zero-overhead timing cut |
| D: Hypervisor | `aether_pr_decoupler` | **215.84 MHz** | 4.633 ns | 6 | 143 | 88 | Fast DPR boundary clamp |
| B: SmartNIC | `aether_pkt_parser` (512b) | **201.86 MHz** | 4.954 ns | 3 | 1,249 | 703 | 3-lvl 512b parser (>103 Gbps on 40nm!) |
| Accel: Crypto | `aether_crypto_hash` | **194.02 MHz** | 5.154 ns | 3 | 271 | 142 | Clean 3-lvl ARX |
| E: Storage | `aether_sql_filter` (512b) | **190.19 MHz** | 5.258 ns | 3 | 2,778 | 842 | 3-lvl 8-lane inline SQL predicate |
| Accel: FinTick | `aether_orderbook_exec` | **139.90 MHz** | 7.148 ns | 33 | 632 | 624 | 1-cycle 16-sym limit compare |
| F: MMU | `aether_tlb` (16-ent Sv39) | **138.58 MHz** | 7.216 ns | 10 | 3,407 | 1,316 | Full 4K/2M/1G + `pd_id` CAM |
| Common | `aether_qos_arbiter` | **90.34 MHz** | 11.069 ns | 14 | 248 | 18 | 4-way WDRR |
| D: Hypervisor | `aether_hyp_firewall` | **89.83 MHz** | 11.132 ns | 10 | 4,300 | 1,765 | 16-tenant 40b range + quota check |
| A: CPU | `aether_bpu` (GShare+BTB) | **76.89 MHz** | 13.005 ns | 8 | 7,761 | 6,216 | Map BTB to BRAM on V80 |
| C: Scheduler | `aether_dep_matrix` (`N=16`) | **43.27 MHz** | 23.110 ns | 26 | 3,521 | 672 | **Real P&R finding**: add 1 pipe stage before LUTRAM read to ~2× Fmax |

*(Full `aether_cpu_top` exceeded the 150s single-core `nextpnr-ecp5` cap on 40nm ECP5 due to its 53 MB netlist; full-CPU/full-SoC Versal VP1552 closure requires Vivado via `boards/v80/build_v80.tcl`.)*
