# Verification & Formal Proof Report (`VERIFICATION.md`)

Verification spans four layers:
1. **Static SV-2023 Elaboration & Lint**: `slang --lint-only` (`make lint`).
2. **Unit & Differential RTL Simulation**: Verilator 5.053 + cocotb 2.1 + pytest (`make test`).
3. **Formal Property Verification**: SymbiYosys (`sby`) + `yosys-smtbmc` + Z3 (`make formal`).
4. **End-to-End Flagship Demonstrations (A–G)**: Cycle-accurate SoC workloads (`make demos`).

*(Updated automatically after each subsystem verification milestone.)*
