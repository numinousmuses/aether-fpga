# Physical Design & Alveo V80 Floorplanning (`PHYSICAL_DESIGN.md`)

## 1. Target Device: AMD Alveo V80 (`xcv80-lsva4737-2MHP-e-S`)

| Resource | Alveo V80 Capacity | Measured AETHER Soft Shell (L4 `xcup`) | Raw Unallocated Fabric | Realistic Usable Tenant Headroom* |
|---|---:|---:|---:|---:|
| LUTs | 2,574,000 | **37,211 (1.45%)** | 98.55% | **~70-80%** |
| Flip-Flops | 5,148,000 | **21,098 (0.41%)** | 99.59% | **~75-85%** |
| LUTRAM / BRAM36 | 3,741 BRAM36 | **380 LUTRAM** / 0 BRAM36 | > 99% | **~80-85%** |
| DSP58 / DSP48 | 10,848 | **20 (0.18%)** | 99.82% | **~90%+** |

> *\*Critical Physical Design Caveat*: Raw subtraction (`100% - 1.45% = 98.55%`) does **not** equal usable tenant accelerator capacity! On a real AMD Alveo V80, physical deployment must reserve budget for (1) the Versal static I/O shell (HBM2e NoC NMUs/NSUs, 2× 200G DCMAC hard IP glue, CPM5 PCIe Gen5 DMA/P2P bridges), (2) Dynamic Function eXchange (DFX) pblock alignment & SLR crossing channels, and (3) safe routing density ceilings (typically ≤ 75-80% LUT utilization to close 350-400 MHz timing without congestion). Realistic net usable tenant headroom is therefore **~70-80%** of the V80 fabric.

## 2. Alveo V80 Board Protocol Adapters (`boards/v80/`)

All vendor-specific interfaces are cleanly isolated behind verified RTL adapters:
- [v80_hbm_axi4_bridge.sv](boards/v80/v80_hbm_axi4_bridge.sv): Full 5-channel ARM AMBA AXI4 master bridge (`AW`/`W`/`B`/`AR`/`R`) with registered valid-before-ready stability, `AWID`/`ARID` routing, and `SLVERR` fault propagation.
- [v80_dcmac_adapter.sv](boards/v80/v80_dcmac_adapter.sv): Dual-clock asynchronous (`390.625 MHz` ↔ `400.0 MHz`) Gray-code CDC wrapper for Versal 200G/400G DCMAC with PHY `tuser_err` frame drops and IEEE 802.3 64B TX pad enforcement.
- [v80_pcie_nvme_p2p_bridge.sv](boards/v80/v80_pcie_nvme_p2p_bridge.sv): Translates Aether-Store 64-byte NVMe SQEs into 8×64-bit PCIe P2P AXI4-MM writes followed by a 32-bit BAR0 SQ Tail Doorbell write.
- [constraints.xdc](boards/v80/constraints.xdc) & [build_v80.tcl](boards/v80/build_v80.tcl): Non-project Vivado/Versal synthesis, floorplanning, and DFX build collateral.

## 2. SLR & Clock-Domain Floorplanning Strategy

- **SLR0 (I/O & Static Shell)**: QSFP56/DCMAC wrappers, Aether-NIC 512-bit datapath, PCIe Gen5 / NVMe Aether-Store host controller, Aether-Hyp static firewall & PR decouplers.
- **SLR1 (Autonomous Compute Control & Memory Core)**: Aether-RV64 CPU cluster, Aether-Sched hardware DAG engine, Aether-MMU L1/L2 TLBs + parallel PTW + HBM2e NoC master ports.
- **SLR2 (Dynamic vFPGA Reconfigurable Regions)**: 4 isolated tenant PR regions (`vFPGA_0..3`) connected across SLR boundaries exclusively through registered `aether_skid_buf` pipelines so inter-SLR super-long-line (SLL) crossings never degrade `clk_core` Fmax.

## 3. Timing-Closure Coding Discipline Enforced in RTL

1. **Zero combinational paths from inputs to outputs across subsystem boundaries**: Every interface passes through `aether_skid_buf` or registered pipeline stages.
2. **Shallow LUT depth (< 8-10 LUT6 levels)**: Wide priority encoders and dependency checks use tree reduction and bitmask matrices rather than chained `if-else` cascades.
3. **Explicit BRAM/LUTRAM inference**: Register files, BTB/PHT, TLB data arrays, FIFOs, and KV tables use clean synchronous read/write templates compatible with both Yosys `synth_xilinx` and Vivado `RAMB36E2`/`RAM64M8`.
4. **Vivado / Versal Batch Flow**: Ready-to-run constraints and non-project Tcl flow live in [boards/v80/constraints.xdc](boards/v80/constraints.xdc) and [boards/v80/build_v80.tcl](boards/v80/build_v80.tcl).
