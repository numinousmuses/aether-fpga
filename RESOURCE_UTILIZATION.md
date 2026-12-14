# FPGA Resource Utilization (`RESOURCE_UTILIZATION.md`)

**Evidence Level: 4 (Post-Synthesis Netlist)**  
**Toolchain**: Yosys `0.69+190` (`read_slang` → `synth_xilinx -family xcup -noiopad`)  
**Reference Capacity**: AMD Alveo V80 (`xcv80-lsva4737-2MHP-e-S`: `2,574,000` LUTs, `5,148,000` FFs, `3,741` BRAM36, `10,848` DSP58)  
**Machine-Readable Source**: [results/synth/xcup_platform_consolidated.json](results/synth/xcup_platform_consolidated.json)

## 1. Platform Breakdown Across All Six Subsystems & Accelerators

| Module | Top Entity | LUTs | FFs | CARRY8 | LUTRAM | DSP48E2 | % of Alveo V80 LUTs |
|---|---|---:|---:|---:|---:|---:|---:|
| **Subsystem A: CPU (Dual-Issue)** | `aether_cpu_top (DUAL=1)` | 14,571 | 10,587 | 525 | **40** | **16** | 0.566% |
| *Subsystem A: CPU (1-Wide DSE ref)* | *`aether_cpu_top (DUAL=0)`* | *12,974* | *10,523* | *465* | *20* | *16* | *0.504%* |
| **Subsystem B: SmartNIC (200G)** | `aether_nic_top` | 2,760 | 3,354 | 195 | 0 | 0 | 0.107% |
| **Subsystem C: Task Scheduler** | `aether_sched_top` | 45,287 | 9,705 | 482 | 0 | 0 | 1.759% |
| **Subsystem D: Fabric Hypervisor** | `aether_hyp_top` | 1,672 | 2,119 | 65 | 0 | 0 | 0.065% |
| **Subsystem E: Comp. Storage** | `aether_store_top` | 6,994 | 10,268 | 191 | 0 | 0 | 0.272% |
| **Subsystem F: Memory Manager** | `aether_mmu_top` | 6,687 | 6,154 | 74 | 0 | 0 | 0.260% |
| **Accelerator: AI Vector MAC** | `aether_vec_mac` | 242 | 189 | 36 | 0 | **4** | 0.009% |
| **Accelerator: Crypto ARX Hash** | `aether_crypto_hash` | 199 | 142 | 17 | 0 | 0 | 0.008% |
| **Accelerator: Financial Tick** | `aether_orderbook_exec` | 284 | 624 | 3 | 0 | 0 | 0.011% |
| **TOTAL AETHER PLATFORM SHELL** | **All 6 Subsystems + 3 Accels** | **78,696** | **43,142** | **1,588** | **40** | **20** | **3.057%** |
| **Remaining Free V80 Fabric** | **Available for Tenant vFPGAs** | **2,495,304** | **5,104,858** | — | — | **10,828** | **96.943%** |

## 2. Common Primitives, Hardcaml DSE & Competitor Reference Points (Same `xcup` Flow)

| Module | LUTs | FFs | Comb. Logic Depth (`ltp -noff`) | Notes |
|---|---:|---:|---:|---|
| `aether_skid_buf` (64-bit) | 68 | 130 | 8 | Zero-bubble timing-closure boundary |
| `aether_qos_arbiter` (4-req) | 55 | 18 | — | Work-conserving WDRR |
| `aether_hc_tree_arb_8` (Hardcaml) | 13 | 0 | **2** | Balanced $O(\log_2 N)$ LUT6 tree |
| `aether_hc_tree_arb_16` (Hardcaml) | 32 | 0 | **4** | Balanced $O(\log_2 N)$ LUT6 tree |
| `aether_hc_tree_arb_32` (Hardcaml) | 67 | 0 | **5** | Balanced $O(\log_2 N)$ LUT6 tree |
| **Corundum `rx_hash.v` (Baseline)** | **1,768** | **226** | **21** | `corundum@1ca0151b` standalone RSS hash alone |

## 3. Key Bottlenecks Identified Directly From Synthesis
1. **`aether_sched_top` (45,287 LUTs)**: 6 parallel 32:1 muxes over the full 256-bit `task_desc_t` dominate LUT count (compare `aether_dep_matrix` alone: only 868 LUTs for 16 slots!). Moving `desc_q` into a shared BRAM36/URAM descriptor store indexed by the 5-bit `disp_task_id_o` will cut Scheduler LUTs by ~15× (~3,000 LUTs).
2. **`aether_store_top` (10,268 FFs)**: The 64-entry KV table (`key_q`/`val_q`) currently has an async reset clear loop, mapping 8,192 bits into FFs instead of 2 `RAMB36E2` blocks — applying the same reset-free RAM inference template proven in `aether_regfile.sv` will immediately reclaim >8,000 FFs.
