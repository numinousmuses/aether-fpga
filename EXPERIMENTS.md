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

## EXP-006: Scheduler Descriptor Mux Bottleneck Discovery (L4)
- **Observation**: Full 6-lane `aether_sched_top` synthesized to 45,287 LUTs despite `aether_dep_matrix` needing < 2,000 LUTs, because 6 parallel `aether_ready_queue` lanes each instantiated a 32:1 mux over the full 256-bit `task_desc_t`.
- **Actionable Next Optimization**: Select the 5-bit `disp_task_id_o` first via Hardcaml balanced tree, then fetch the 256-bit `task_desc_t` from a shared BRAM36/URAM descriptor bank (~3,000 LUTs total — a ~15× LUT reduction!).
