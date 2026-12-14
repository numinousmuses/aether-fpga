# Known Limitations & Honest Scope Boundaries (`LIMITATIONS.md`)

In strict accordance with our Evidence Level discipline, we explicitly separate what has been **measured and proven locally** from what still requires **proprietary AMD Vivado + physical Alveo V80 hardware**:

1. **Physical Alveo V80 & AMD Vivado Closure (Evidence Level 6 — Not Executed Locally)**:
   - This development workstation (Apple M5 Pro macOS arm64) runs `Verilator 5.053`, `Yosys 0.69+190 (read_slang + synth_xilinx -family xcup + synth_ecp5)`, `nextpnr-ecp5 0.11.1`, `SymbiYosys + Z3 4.15.5`, `Slang 12.0`, `cocotb 2.1`, `OCaml/Hardcaml v0.17.0`, `Rust 1.100`, and `Clang C++23`, but does **not** have a local proprietary AMD Vivado/Versal license or physical Alveo V80 PCIe card attached.
   - **What IS proven at Level 5 (Real Post-Place-and-Route)**: Out-of-context placement, routing, and static timing analysis via `nextpnr-ecp5` on a 40nm LUT4 Lattice ECP5-85F (`results/synth/ecp5_pnr_level5.json`), confirming real routed clock closure (e.g., 238.8 MHz for the 512-bit SmartNIC parser, 219.7 MHz for the 512-bit SQL filter, 152.6 MHz for the 16-entry Sv39 TLB).
   - **What STILL requires Vivado / Alveo V80 (Level 6)**: Full-system Versal VP1552 place-and-route, SLR/DFX pblock timing closure, physical QSFP56 200G/400G Ethernet transceivers, physical HBM2e bandwidth measurement, physical PCIe Gen5 NVMe SSD peer-to-peer DMA, and board-level wattmeter / Versal SysMon power measurements (run via `boards/v80/build_v80.tcl` on a Vivado host).
2. **Simulation-Derived Nanosecond Latencies**:
   - All nanosecond datapath latencies reported for AETHER (e.g., 15.0 ns p50 / 20.0 ns p99 Financial Tick-to-Trade, 22.5 ns p50 / 27.5 ns p99 AI RPC under 20% TX backpressure) are **Evidence Level 3 cycle-accurate RTL cycle counts converted at an assumed 400 MHz Versal `clk_core`** — NOT physically probed silicon oscilloscope/hardware-timestamp measurements.
3. **Usable Tenant Fabric Headroom Caveat**:
   - Although the optimized AETHER soft platform shell synthesizes to **37,211 LUTs (1.45% of V80 LUTs)** and **21,098 FFs (0.41%)** at Level 4, raw subtraction (`98.55%`) does **not** represent usable tenant capacity once Versal static I/O shell overhead (HBM2e NoC, DCMAC, CPM5 PCIe), DFX pblock boundaries, and ≤ 75–80% routable density limits are accounted for (~70–80% realistic tenant headroom).
4. **Power Model Evidence Level**:
   - `benchmarks/models/aether_power_model.py` (`48.15 W` estimated Alveo V80 platform power, `1.15 W` soft shell dynamic power) is an **Evidence Level 1/4 analytical XPE-class estimate** driven by measured Level 4 cell counts — NOT a Level 6 physical wattmeter measurement.
5. **CPU ISA & Full Linux Boot Scope**:
   - `Aether-RV64` is differentially verified bit-exact against our golden model across **RV64IMAC (including 16-bit compressed `C/Zca` mixed-width dual-issue) + Zicsr + M-mode traps + `X_AETHER`** — including 4,885-insn randomized fuzzing and native `rustc --target riscv64imac-unknown-none-elf` CoreMark-style Rust execution (`1,512` commits, `-26.6%` RVC code-size reduction). Floating-point (`F`/`D`) and full SMP Linux 6.x kernel boot with coherent caches + OpenSBI/PLIC/CLINT remain staged extensions beyond the current bare-metal/Rust control-plane milestone.
6. **SmartNIC Protocol Scope**:
   - `Aether-NIC` supports wire-speed IPv4 + IPv6 (`0x86DD`) parsing, hardware RFC 1071 IPv4 RX verification & TX checksum generation, programmable match-action steering, token-bucket QoS, and 16-entry hardware RoCEv2 BTH PSN / TCP SEQ out-of-order tracking. Full stateful TCP reassembly/congestion control (TOE) and TLS/QUIC crypto remain out of scope for the minimal low-latency shell.
6. **NVMe Media Latency vs. Controller Overhead**:
   - Subsystem E (`Aether-Store`) strictly separates hardware NVMe SQE construction overhead (1 cycle / 2.5 ns @ 400 MHz) and 512-bit inline SQL filtering from unavoidable physical NAND flash read latency (10–70 µs).
7. **Multi-Tenant Security Boundaries**:
   - Hardware `pd_id` firewalling, unforgeable stamping, DPR boundary clamping, deterministic state zeroization, and zero-stale `IOTINVAL_PD` are formally proven via SymbiYosys k-induction, **but do not claim immunity to physical power/EM/thermal/voltage-droop side channels or malicious untrusted raw bitstreams** (documented in [SECURITY.md](SECURITY.md)).
