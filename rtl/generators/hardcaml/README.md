# AETHER Hardcaml Parameterized Hardware Generators

Uses Jane Street's **Hardcaml** (OCaml) to generate families of recursively structured, balanced-tree hardware blocks for automated FPGA Design-Space Exploration (DSE):
- `aether_hc_tree_arb_{8,16,32}.v`: Recursively balanced $O(\log_2 N)$ LUT6 priority encoders.
- `aether_hc_dep_wakeup_{16,32}.v`: Parameterized O(1) parallel DAG dependency wakeup arrays.

## Build & Emit Verilog

```bash
eval $(opam env --switch=aether)
dune exec ./aether_dse_gen.exe -- generated
```
