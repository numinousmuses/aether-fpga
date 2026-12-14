# Analytical Performance Models (`PERFORMANCE_MODELS.md`)

**Evidence Level: 1 (Analytical Estimates)** — generated reproducibly via `make models` ([benchmarks/models/aether_perf_model.cpp](benchmarks/models/aether_perf_model.cpp)) and saved to `results/models/analytical_ceilings.json`.

## 1. Fundamental Insight: Why Dual-Issue Beats Both 1-Wide and 4-Wide OoO on FPGAs

On an FPGA (6-input LUTs + synchronous BRAM + routing-dominated delay), application throughput is $T = \text{IPC} \times F_{\max}$. Widening an ASIC-style OoO pipeline from 2-wide to 4-wide roughly quadruples wakeup/bypass/register-file mux complexity, collapsing $F_{\max}$ from ~400 MHz to ~180–220 MHz and burning ~4× the LUTs:

$$\text{CPI}_{\text{eff}} = \frac{1}{\text{IPC}_{\text{ideal}}} + \frac{\text{MPKI}_{\text{br}}}{1000}\cdot P_{\text{br}} + \frac{\text{MPKI}_{\text{L1D}}}{1000}\cdot P_{\text{L1D}}$$

| Architecture Class | Issue Width | Target $F_{\max}$ | $\text{IPC}_{\text{eff}}$ | Est. CoreMark/MHz | Est. Total CoreMark | Est. LUTs | CoreMark/kLUT |
|---|---:|---:|---:|---:|---:|---:|---:|
| Scalar High-Fmax (FROST-class) | 1 | 450 MHz | 0.86 | 2.71 | ~1,219 | ~8.5k | 143.4 |
| **Aether-RV64 (FPGA-Native Dual-Issue)** | **2** | **400 MHz** | **1.47** | **4.63** | **~1,852** | **~16.5k** | **112.3** |
| Wide ASIC-Style OoO (BOOM-class) | 4 | 220 MHz | 2.45 | 7.72 | ~1,698 | ~62.0k | 27.4 |

> **Key Takeaway**: A 2-wide FPGA-native pipeline with BRAM/LUTRAM banked RF and direct `X_AETHER` accelerator instructions matches or exceeds 4-wide OoO wall-clock throughput while consuming ~3.8× fewer LUTs, freeing fabric for accelerators and SmartNIC/Storage pipelines.

## 2. SmartNIC Throughput & Latency Ceiling

With a 512-bit (`64 B/beat`) cut-through streaming datapath at $f = 390.625\text{ MHz}$:
- Single lane raw bandwidth: $512 \times 390.625\text{ MHz} = \mathbf{200.0\text{ Gbps}}$.
- Minimum-size 64 B Ethernet frames (84 B on wire including 20 B preamble+SFD+IFG): $\frac{200\times 10^9}{84 \times 8} = \mathbf{297.6\text{ Mpps}}$.
- Internal cut-through pipeline latency (7 cycles: 2 parser + 2 classifier/ACL + 1 QoS + 2 net2sched/egress): $7 \times 2.56\text{ ns} = \mathbf{17.9\text{ ns}}$ (excluding unavoidable QSFP/CMAC SerDes PHY latency).
- Multi-port scaling: 2 lanes → **400 Gbps**, 4 lanes → **800 Gbps** on Alveo V80's 4×200G QSFP56 cages.

## 3. Hardware Task Scheduler Ceiling (Little's Law & M/D/1)

- 6 heterogeneous engine lanes @ 400 MHz, 1 scheduling decision/cycle/lane → **2.4 billion decisions/s** peak aggregate.
- Ready-task dispatch = 2 cycles (**5.0 ns**); null-task complete launch-and-return = 8 cycles (**20.0 ns**).
- Compared against an optimized ~2.0 µs host-mediated PCIe/user-queue dispatch, Aether-Sched achieves **100× lower launch overhead**.

## 4. Computational Storage Bandwidth & Selectivity Ceiling

For 4× NVMe Gen4/Gen5 SSDs delivering 7.0 GB/s each (**28.0 GB/s raw scan**):
- Inline 512-bit SQL predicate filter @ 400 MHz processes $64\text{ B} \times 400\text{ MHz} = 25.6\text{ GB/s}$ per lane (2 lanes easily absorb >50 GB/s).
- At 5% row selectivity, egress drops from 28.0 GB/s to **1.4 GB/s** (**20× reduction** in PCIe/DRAM/network traffic and **11.7× speedup** over a 2.4 GB/s single-thread host scan).
- Note: Controller overhead (~10–20 cycles = 25–50 ns) is strictly separated from unavoidable NAND flash media latency (~10–70 µs).

## 5. Hardware MMU Translation Ceiling

- 4 parallel L1 TLB lanes @ 400 MHz → **1.6 billion translations/s** peak.
- At 99.2% L1+L2 TLB hit rate with 1-cycle hit and 18-cycle 3-level Sv39 PTW miss penalty:
  $$L_{\text{avg}} = 0.992 \times 1 + 0.008 \times (1 + 18) = \mathbf{1.14\text{ cycles}} \approx \mathbf{2.86\text{ ns}}$$
