# Architectural Experiments & Design-Space Exploration Log (`EXPERIMENTS.md`)

Every experiment records **Hypothesis → Measurement → Trade-offs → Decision**.

## EXP-001: Analytical Width vs. Frequency Ceiling for FPGA RISC-V Core (L1)
- **Hypothesis**: On 6-input LUT FPGAs, a 2-wide FPGA-native core with banked LUTRAM RF achieves higher throughput/LUT than both 1-wide scalar and 4-wide ASIC OoO.
- **Result (L1)**: `benchmarks/models/aether_perf_model.cpp` predicts 2-wide @ 400 MHz achieves ~1,850 CoreMark (112.1 CM/kLUT) vs 4-wide OoO @ 220 MHz (~1,627 CoreMark, 26.2 CM/kLUT).
- **Decision**: **RETAIN** 2-wide FPGA-native architecture and validate empirically in EXP-002.

## EXP-002: Controlled RTL + Synthesis DSE — Scalar 1-Wide vs Dual-Issue 2-Wide Aether-RV64 (L3 + L4)
- **Hypothesis**: Adding a second ALU issue lane backed by an LVT 4R2W LUTRAM register file improves real IPC far more than it increases Xilinx LUT usage.
- **Implementation**: Parameterized `aether_cpu_top` (`DUAL_ISSUE = 0` vs `1`) verified on an identical 32-iteration unrolled checksum kernel (`verification/unit/test_cpu.py`) and synthesized to Xilinx `xcup`.
- **Measured Results**:
  - `DUAL_ISSUE = 0`: **1.000 IPC** (327 cycles), **12,974 LUTs**, 10,523 FFs, **20 LUTRAMs**, 16 DSP48E2 → `0.771 IPC / 10k LUT`
  - `DUAL_ISSUE = 1`: **1.668 IPC** (196 cycles, **+66.8%**), **14,571 LUTs (+12.3%)**, 10,587 FFs (+0.6%), **40 LUTRAMs**, 16 DSP48E2 → **`1.145 IPC / 10k LUT` (+48.5% perf/LUT!)**
- **Decision**: **RETAIN** `DUAL_ISSUE = 1` as default `Aether-RV64` configuration.

## EXP-003: FPGA LUTRAM Inference Rule Discovery on LVT Register File (L4)
- **Observation**: Initial Yosys `read_slang` synthesis rejected `(* ram_style = "distributed" *)` on `bank0`/`bank1` in `aether_regfile.sv` because an `if (!rst_n) for (i=0; i<32; i++) bank[i] <= 0;` async reset loop cannot physically map onto Xilinx `RAM32M`/`RAM64M` primitives.
- **Fix**: Moved RAM array writes into a reset-free `always_ff @(posedge clk)` while keeping async reset strictly on the 32-bit `lvt_q` flip-flop vector.
- **Result**: Immediate clean inference of **20 LUTRAMs** (1-wide) and **40 LUTRAMs** (2-wide), passing full RV64 simulation regression.
- **Decision**: **RETAIN** reset-free RAM inference template across all future FPGA memories.

## EXP-004: Hardware DAG Matrix & Sv39 TLB Scaling Curves (L4)
- **Measured (`results/synth/dse_and_accel_xcup.json`)**:
  - `aether_dep_matrix`: `N=8` → 307 LUTs / 2,176 FFs; `N=16` → 868 LUTs / 4,480 FFs (quadratic $O(N^2)$ wakeup mask stays < 1k LUTs up to 16 tasks!).
  - `aether_tlb` (per lane): `N=8` → 751 LUTs / 659 FFs; `N=16` → 1,605 LUTs / 1,316 FFs (linear ~100 LUTs/entry CAM scaling).
- **Decision**: **RETAIN** 16-entry L1 micro-TLBs per lane (6,687 LUTs total for 4 parallel lanes + PTW + QoS).

## EXP-005: Hardcaml Recursive Balanced-Tree Priority Encoder DSE (L4)
- **Hypothesis**: Functional OCaml/Hardcaml recursion generates strictly $O(\log_2 N)$ LUT6 depth priority arbiters cleaner than iterative Verilog loops.
- **Measured (`rtl/generators/hardcaml/aether_dse_gen.ml` → Yosys `xcup` `ltp -noff`)**:
  - `N = 8` → **13 LUTs**, comb. depth **2**
  - `N = 16` → **32 LUTs**, comb. depth **4**
  - `N = 32` → **67 LUTs**, comb. depth **5**
- **Decision**: **RETAIN** Hardcaml tree generator for high-fan-in scheduler/interconnect arbitration.

## EXP-006: Scheduler Split-Metadata + Reset-Free LUTRAM Optimization (L4)
- **Hypothesis**: Separating lightweight 22-bit scheduling metadata (`engine`, `priority`, `deadline`) from the 256-bit `task_desc_t` payload stored in a reset-free distributed LUTRAM (`RAM32M16`) eliminates 6× 32:1 256-bit LUT mux trees across `aether_ready_queue`.
- **Implementation**: Refactored `aether_dep_matrix.sv`, `aether_ready_queue.sv`, and `aether_sched_top.sv` to arbitrate on 22-bit metadata first, then index reset-free `desc_ram` by the winning 5-bit `disp_id`.
- **Measured Result (L4 Yosys `xcup`)**:
  - Before: `45,287 LUTs`, `9,705 FFs`, `0 LUTRAM`
  - After: **`11,238 LUTs (-75.2%)`**, **`2,089 FFs (-78.5%)`**, **`114 RAM32M16 LUTRAMs`**
  - Formal `dep_matrix.sby` k-induction and all unit/SoC simulations continue to **PASS**.
- **Decision**: **RETAIN**.

## EXP-007: Storage KV Engine Reset-Free LUTRAM Optimization (L4)
- **Hypothesis**: Decoupling the 64-bit `valid_q` reset bitmap from the 64×132-bit `kv_ram` in `aether_kv_engine.sv` allows Xilinx `RAM64X1S` distributed RAM inference instead of exploding 8,448 bits into FFs.
- **Measured Result (L4 Yosys `xcup`)**:
  - Before: `6,994 LUTs`, `10,268 FFs`, `0 LUTRAM`
  - After: **`2,018 LUTs (-71.1%)`**, **`1,820 FFs (-82.3%)`**, **`132 RAM64X1S LUTRAMs`**
  - Combined with EXP-006, total AETHER platform shell dropped from `78,696 LUTs` → **`39,671 LUTs (-49.6%)`** and `43,142 FFs` → **`27,078 FFs (-37.2%)`**.
- **Decision**: **RETAIN**.

## EXP-008: Full-SoC 10,000-Cycle Backpressure Stress Discovery (L3)
- **Observation**: Running 10,000 continuous cycles of mixed AI RPC + FinTick + CPU `X_AETHER` + adversarial DMA under 20% TX / 25% HBM backpressure uncovered 3 integration hazards invisible in 50-cycle demos (scheduler slot exhaustion after 32 tasks, stale `rpc_want_reply_q` cross-producer leakage, and unbuffered RPC TX drops under TX stalls).
- **Fix**: Added an autonomous hardware slot reaper (immediate NIC reap + 15-cycle CPU grace window), completion/reuse reply-flag clearing, and a 16-entry `aether_sync_fifo` (`u_rpc_tx_fifo`) in `aether_soc_top.sv`.
- **Measured Result**: **0 deadlocks, 0 packet loss (409/409), 0 security leaks (425/425 blocked), 1,089 CPU `X_AETHER` loops** over 10,000 cycles.
- **Decision**: **RETAIN**.

## EXP-009: Closed-Loop Level 5 Post-P&R Optimization (`aether_dep_matrix` & `aether_bpu`) (L4 + L5)
- **Observation (from real `nextpnr-ecp5` STA)**:
  1. `aether_dep_matrix` (`N=16`) closed at only `43.27 MHz` (`23.11 ns`, 26 LUT4 levels) because the linear `for` priority encoder synthesized into a serial $O(N)$ LUT chain.
  2. `aether_bpu` exploded into `7,761 LUT4` and `6,216 FFs` (`76.89 MHz`) because async reset loops blocked distributed RAM inference on the BTB/PHT/RAS arrays.
- **Fix**:
  1. Replaced the serial priority loop in `aether_dep_matrix.sv` with carry-chain lowest-free-slot isolation (`free_vec & (~free_vec + 1)`) + 2-level balanced OR-tree + 1-bit `free_oh` match.
  2. Moved `pht_ram`, `btb_tag_ram`, `btb_tgt_ram`, and `ras_ram` in `aether_bpu.sv` to reset-free `(* ram_style = "distributed" *)` arrays, keeping async reset strictly on `btb_valid_q` / `ghr_q` / `ras_sp_q`.
- **Measured Result (L5 `nextpnr-ecp5` + L4 `xcup`)**:
  - `aether_dep_matrix` (`N=16`): **`43.27 → 77.66 MHz (+79.5% Fmax)`**, critical path **`23.11 ns (26 lvls) → 12.88 ns (12 lvls)`**, `dep_matrix.sby` k-induction **PASS**.
  - `aether_bpu`: **`76.89 → 113.29 MHz (+47.3% Fmax)`**, **`7,761 → 1,872 LUT4 (-75.9%)`**, **`6,216 → 72 FFs (-98.8%)`**.
  - `Aether-RV64` (`xcup` L4, even after adding RV64C!): **`14,571 → 11,785 LUTs (-19.1%)`**, **`10,587 → 4,461 FFs (-57.9%)`**, **`40 → 130 LUTRAMs`**.
- **Decision**: **RETAIN**.

## EXP-010: Native RV64C (`Zca`) Code-Density & Mixed-Width Dual-Issue Evaluation (L3 + L4)
- **Hypothesis**: Adding dual combinational 16-bit RVC expanders (`aether_rvc_decoder.sv`) with mixed-width 16b/32b dual-issue cuts real Rust binary size by >25% for <1k LUTs.
- **Measured Result**: Compiling a CoreMark-style Rust kernel (CRC-16 + 4-state FSM + 4×4 Matrix MAC) with `rustc --target riscv64imac-unknown-none-elf -C opt-level=2` shrank `.text.entry` from `1,308 B → 960 B` (**-26.61%**, 174 RVC + 153 RV32) and executed **1,512 bit-exact commits (`1.029 IPC`, 325 dual-issue cycles, 0 mismatches)** for only **+981 LUTs / +18 FFs** on `xcup`.
- **Decision**: **RETAIN**.
