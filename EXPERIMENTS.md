# Architectural Experiments & Design-Space Exploration Log (`EXPERIMENTS.md`)

Every architectural decision records: **Hypothesis → Architecture → Implementation → Resource Usage → Performance → Correctness → Trade-offs → Decision (Retain/Reject)**.

## EXP-001: Analytical Width vs. Frequency Trade-Off for FPGA RISC-V Core (L1)
- **Hypothesis**: On 6-input LUT FPGAs, a 2-wide FPGA-native superscalar pipeline with banked LUTRAM/BRAM RF achieves higher wall-clock performance per LUT than both 1-wide scalar (IPC-limited) and 4-wide ASIC-style OoO (Fmax & LUT-limited).
- **Model**: `benchmarks/models/aether_perf_model.cpp` (`results/models/analytical_ceilings.json`).
- **Result (L1)**: 2-wide @ 400 MHz achieves ~1,852 CoreMark (112.3 CM/kLUT) vs 4-wide OoO @ 220 MHz at ~1,698 CoreMark (27.4 CM/kLUT) — 4.1× better CoreMark/kLUT.
- **Decision**: **RETAIN** 2-wide FPGA-native pipeline as primary `Aether-RV64` architecture; validate via RTL DSE sweep (1-wide vs 2-wide) in M13.
