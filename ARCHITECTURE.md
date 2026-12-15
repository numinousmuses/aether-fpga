# AETHER System Architecture (`ARCHITECTURE.md`)

## 1. Why Conventional Host-Centric FPGA Architectures Hit a Wall

In a conventional PCIe-attached FPGA accelerator system, every meaningful event crosses the PCIe bus twice and pays OS/driver/CPU-cache synchronization overhead:

```
Packet/NVMe Data → PCIe → Host DRAM → Host CPU IRQ/Poll → Driver → PCIe MMIO → FPGA
                                                                                  ↓
Packet/NVMe Out  ← PCIe ← Host DRAM ← Host CPU IRQ/Poll ← Driver ← PCIe DMA  ← FPGA
```

Even with DPDK, SPDK, or Coyote's user-space queues, host-mediated dispatch typically costs **1.5-12 µs** per task launch, burns host CPU cores on polling/bookkeeping, and duplicates every payload across PCIe + host DRAM.

**AETHER inverts the hierarchy.** The host CPU is reduced to optional initial configuration/provisioning; all steady-state control, scheduling, address translation, isolation, networking, and computational storage stay **inside the FPGA**:

```mermaid
flowchart TB
    subgraph NET["External 200G/400G Ethernet"]
        ETH["QSFP56 / CMAC / DCMAC"]
    end
    subgraph STOR["External NVMe SSDs"]
        NVME["PCIe P2P / Direct NVMe"]
    end

    subgraph FPGA["AETHER Autonomous FPGA SoC (AMD Alveo V80 Target)"]
        NIC["Subsystem B: Aether-NIC<br/>512b Cut-Through + Parser + QoS + Net2Sched"]
        SCHED["Subsystem C: Aether-Sched<br/>Hardware DAG Engine + O(1) Wakeup + Multi-Lane Dispatch"]
        CPU["Subsystem A: Aether-RV64<br/>Dual-Issue RV64IMAC + Sv39 + X_AETHER"]
        HYP["Subsystem D: Aether-Hyp<br/>pd_id Firewall + PR Decoupler + IRQ Virt"]
        STORE["Subsystem E: Aether-Store<br/>NVMe SQ/CQ + 512b SQL Filter + KV Engine"]
        MMU["Subsystem F: Aether-MMU<br/>Multi-Lane L1/L2 Sv39 TLB + PTW + WDRR QoS"]
        ACC["vFPGA Accelerator Slots<br/>AI Vector MAC | Crypto | Financial Order-Book"]
        MEM["HBM2e / DDR4-5 Channels"]

        ETH <--> NIC
        NVME <--> STORE
        NIC -->|"Direct Task Desc (2 cyc)"| SCHED
        NIC <-->|"512b Zero-Copy Stream"| STORE
        NIC <-->|"DMA via Firewall"| HYP
        CPU -->|"X_AETHER 1-cyc submit"| SCHED
        SCHED -->|"Multi-Lane Dispatch"| ACC
        SCHED -->|"Storage Tasks"| STORE
        SCHED -->|"TX Tasks"| NIC
        ACC <-->|"Mem Req (pd_id, VA)"| HYP
        CPU <-->|"Mem Req (pd_id, VA)"| HYP
        STORE <-->|"DMA Req (pd_id, VA)"| HYP
        HYP -->|"Authorized Req"| MMU
        MMU <-->|"Translated PA + QoS"| MEM
    end
```

---

## 2. FPGA-Native Design Principles Applied Across Every Subsystem

| ASIC Textbook Habit (Avoided) | FPGA Physical Reality (UltraScale+ / Versal) | AETHER FPGA-Native Design |
|---|---|---|
| Large multi-port FF register files (e.g., 8R4W 128-entry) | Huge LUT mux trees kill Fmax & burn 20k+ LUTs | **Replicated LUTRAM/BRAM banked RF** (2× 2R1W banks per write port + LVT/banked scheme) |
| Deep combinational CAM wakeup in OoO RS | Wide comparators have poor routing fanout | **Bitmask Dependency Matrix** in `Aether-Sched` (1-bit AND/OR per task pair -> single LUT6 level!) |
| Centralized AXI crossbar for all data + control | Single crossbar becomes routing & latency bottleneck | **Split Topology**: lightweight control/CSR crossbar + direct point-to-point 512b streaming links (`NIC↔Sched`, `Store↔NIC`, `Sched↔Accel`) |
| Combinational `ready` propagation across modules | Cross-SLR `ready` fan-in creates critical path | **Skid-Buffer Boundary Discipline** (`aether_skid_buf`) isolating `valid` and `ready` registers |
| Software page-fault / IOMMU map per DMA | µs-scale CPU trap stalls accelerators | **Multi-Lane L1/L2 Sv39 TLB + Autonomous PTW** with 1-cycle cached translation and hardware `pd_id` enforcement |
| Software-managed NVMe + host SQL filtering | PCIe & host DRAM saturate on raw scans | **Inline 512-bit Streaming SQL Filter & KV Lookup** in `Aether-Store` filtering at 25.6 GB/s before DRAM |

---

## 3. Clock Domain & Reset Architecture

1. **`clk_core` (400 MHz target on V80)**: Drives Aether-RV64, Aether-Sched, Aether-Hyp, Aether-MMU, and Accelerator Slots. Having CPU, Scheduler, Hypervisor, and MMU in one synchronous domain eliminates CDC latency on the sub-100 ns launch-and-return critical path!
2. **`clk_net` (390.625 MHz target for 200G @ 512b)**: Drives Ethernet MAC + Aether-NIC parser/shaper; crosses to `clk_core` via `aether_cdc_fifo` (Gray-code pointers, 2-FF synchronizers).
3. **`clk_stor` (350 MHz target)**: Drives PCIe/NVMe controller + inline filter; crosses cleanly to `clk_core` / `clk_hbm`.
4. **Reset**: Active-low asynchronous assert, synchronous deassert reset tree (`rst_n`), with per-vFPGA-slot software-controlled synchronous soft-reset via `aether_pr_decoupler`.

---

## 4. Standardized Accelerator Contract

Every hardware accelerator (built-in or tenant-loaded into a vFPGA slot) attaches through four orthogonal channels:
1. **Task Launch/Complete (`task_in` / `task_done`)**: Receives `task_desc_t` from Aether-Sched; returns `(task_id, status, result64)` and optionally spawns nested child tasks via `child_task_out`.
2. **Translated Memory Port (`mem_req` / `mem_resp`)**: Issues virtual addresses tagged with the slot's immutable hardware-stamped `pd_id` (tenants cannot spoof `pd_id`!).
3. **Optional Streaming Port (`axis512_rx` / `axis512_tx`)**: Direct zero-copy stream from SmartNIC or Storage Engine.
4. **Capability & Telemetry Sideband**: Hardware performance counters (busy cycles, stalls, bytes moved) readable by Aether-Hyp and Aether-RV64.
