# Reproducibility Guide (`REPRODUCIBILITY.md`)

Every analytical estimate, RTL simulation metric, formal proof, and Xilinx UltraScale+ synthesis table in this repository is generated deterministically from version-controlled scripts.

## Verified Reference Environment
- **Host**: Apple M5 Pro (18 cores, 48 GB RAM), macOS arm64
- **RTL Simulation**: Verilator `5.053`, cocotb `2.1.0`, pytest `9.1.1`
- **RTL Linting**: Slang `12.0.0`
- **FPGA Synthesis**: Yosys `0.69+190` (`read_slang` + `synth_xilinx -family xcup`)
- **Formal Verification**: SymbiYosys (`sby`) + `yosys-smtbmc` + Z3 `4.15.5`
- **Hardware Generation**: OCaml `5.2.1` + Hardcaml + Dune
- **Software**: Rust `1.100.1`, Apple Clang `21.0.0` (`-std=c++23`)

## Exact Reproduction Commands

```bash
# 1. Analytical Ceilings (Evidence Level 1)
make models
# Output: results/models/analytical_ceilings.json

# 2. Static SV-2023 Elaboration & Lint
make lint

# 3. Cycle-Accurate RTL Simulation & Microbenchmarks (Evidence Level 3)
make test
# Output: results/sim/*.json

# 4. Flagship End-to-End Demonstrations A-G (Evidence Level 3)
make demos
# Output: results/sim/demos_*.json

# 5. Formal Verification Proofs (SymbiYosys + Z3)
make formal
# Output: results/formal/formal_summary.json

# 6. Xilinx UltraScale+ Synthesis & Resource Utilization (Evidence Level 4)
make synth
# Output: results/synth/xcup_synthesis_summary.json

# 7. Software Control Plane & Runtime Verification
make sw

# 8. Pinned Competitor Baseline Reproduction
python3 baselines/scripts/fetch_baselines.py
```
