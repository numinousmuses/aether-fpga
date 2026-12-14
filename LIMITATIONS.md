# Known Limitations & Honest Scope Boundaries (`LIMITATIONS.md`)

In strict accordance with our Evidence Level discipline:

1. **Physical Hardware Availability (Evidence Levels 5–6)**:
   - This development machine (Apple M5 Pro macOS) has `Verilator 5.053`, `Yosys 0.69+190 (read_slang + synth_xilinx -family xcup)`, `SymbiYosys + Z3/Bitwuzla`, `Slang 12.0`, `cocotb 2.1`, `Rust 1.100`, and `Clang C++23`, but does **not** have a local AMD Vivado license or physical Alveo V80 board attached.
   - Therefore, all results produced locally are explicitly classified as **Level 1 (Analytical)**, **Level 3 (Cycle-Accurate Verilator RTL Simulation)**, and **Level 4 (Yosys Xilinx UltraScale+ Post-Synthesis)**.
   - Post-place-and-route timing (`Level 5`) and physical Alveo V80 board measurements (`Level 6`) require running `boards/v80/build_v80.tcl` in Vivado/Versal on an Alveo V80 host.
2. **Physical PHY / Hard IP Boundaries**:
   - External Ethernet SerDes/CMAC/DCMAC, PCIe Gen5 hardened root/endpoint blocks, HBM2e hard memory controllers, and Versal PMC partial reconfiguration engines are modeled via clean, standards-compliant behavioral/cycle-accurate models in simulation (`simulation/`) and abstracted behind board-specific wrappers in `boards/v80/`.
3. **CPU ISA Scope in Initial Release**:
   - Aether-RV64 implements full RV64I, M (multiply/divide), A (LR/SC/AMO), C (16-bit compressed expander), Zicsr, Zifencei, M/S/U privilege traps, Sv39 MMU integration, and `X_AETHER` accelerator dispatch. Floating-point (F/D) and full RVV 1.0 vector units are staged as modular extensions (with vector compute offloaded immediately to the `aether_vec_mac` accelerator engine).
4. **NVMe Media Latency vs Controller Overhead**:
   - In Subsystem E (`Aether-Store`), we rigorously separate hardware controller/filter overhead (measured in nanoseconds/cycles) from physical NAND flash media latency (10–70 µs, modeled explicitly in our NVMe SSD device simulator).
5. **Security Boundaries**:
   - See [SECURITY.md](SECURITY.md) for physical side-channel and untrusted-bitstream caveats.
