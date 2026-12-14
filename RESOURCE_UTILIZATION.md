# FPGA Resource Utilization (`RESOURCE_UTILIZATION.md`)

Measured via `make synth` (`yosys -m slang` → `synth_xilinx -family xcup -flatten` → `stat` + `ltp`).
Target capacity reference: **AMD Alveo V80** (`2,574,000` LUTs, `5,148,000` FFs, `3,741` BRAM36, `10,848` DSP).

*(Populated in Milestone M13 from `results/synth/xcup_synthesis_summary.json`.)*
