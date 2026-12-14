# Physical Design & Alveo V80 Floorplanning (`PHYSICAL_DESIGN.md`)

## 1. Target Device: AMD Alveo V80 (`xcv80-lsva4737-2MHP-e-S`)

| Resource | Alveo V80 Capacity | AETHER Platform Shell Target Budget | Remaining for User vFPGA Accelerators |
|---|---:|---:|---:|
| LUTs | 2,574,000 | < 150,000 (< 6%) | > 94% |
| Flip-Flops | 5,148,000 | < 220,000 (< 4.3%) | > 95% |
| BRAM36 | 3,741 | < 256 (< 6.8%) | > 93% |
| URAM288 | 1,197 | < 64 (< 5.3%) | > 94% |
| DSP58 | 10,848 | < 128 (< 1.2%) | > 98% |

## 2. SLR & Clock-Domain Floorplanning Strategy

- **SLR0 (I/O & Static Shell)**: QSFP56/DCMAC wrappers, Aether-NIC 512-bit datapath, PCIe Gen5 / NVMe Aether-Store host controller, Aether-Hyp static firewall & PR decouplers.
- **SLR1 (Autonomous Compute Control & Memory Core)**: Aether-RV64 CPU cluster, Aether-Sched hardware DAG engine, Aether-MMU L1/L2 TLBs + parallel PTW + HBM2e NoC master ports.
- **SLR2 (Dynamic vFPGA Reconfigurable Regions)**: 4 isolated tenant PR regions (`vFPGA_0..3`) connected across SLR boundaries exclusively through registered `aether_skid_buf` pipelines so inter-SLR super-long-line (SLL) crossings never degrade `clk_core` Fmax.

## 3. Timing-Closure Coding Discipline Enforced in RTL

1. **Zero combinational paths from inputs to outputs across subsystem boundaries**: Every interface passes through `aether_skid_buf` or registered pipeline stages.
2. **Shallow LUT depth (< 8–10 LUT6 levels)**: Wide priority encoders and dependency checks use tree reduction and bitmask matrices rather than chained `if-else` cascades.
3. **Explicit BRAM/LUTRAM inference**: Register files, BTB/PHT, TLB data arrays, FIFOs, and KV tables use clean synchronous read/write templates compatible with both Yosys `synth_xilinx` and Vivado `RAMB36E2`/`RAM64M8`.
4. **Vivado / Versal Batch Flow**: Ready-to-run constraints and non-project Tcl flow live in [boards/v80/constraints.xdc](boards/v80/constraints.xdc) and [boards/v80/build_v80.tcl](boards/v80/build_v80.tcl).
