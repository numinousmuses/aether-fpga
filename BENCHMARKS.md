# System-Wide Benchmark Scorecard (`BENCHMARKS.md`)

Every entry below is strictly tagged with its **Measurement Evidence Level**:
- **L1**: Analytical estimate (`make models`)
- **L3**: Cycle-accurate Verilator + cocotb RTL simulation (`make test`, `make demos`)
- **L4**: Yosys Xilinx UltraScale+ (`synth_xilinx -family xcup`) post-synthesis (`make synth`)
- **L5/L6**: Post-P&R / Physical Alveo V80 board measurement (not yet run; requires Vivado + V80)

*(Tables below will be populated with real measured L3 and L4 numbers as each subsystem passes verification and synthesis.)*

## Baseline Analytical Ceilings (L1 — `results/models/analytical_ceilings.json`)

Populated by `make models`.
