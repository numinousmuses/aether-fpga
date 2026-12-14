# AETHER Platform Technical Specification (`SPEC.md`)

## 1. Platform Objectives & Scope

**AETHER** is an autonomous, host-independent FPGA computing platform targeting high-end datacenter FPGAs — specifically **AMD Alveo V80** (Versal HBM `xcv80-lsva4737-2MHP-e-S`: ~2.57M LUTs, ~5.15M FFs, 3,741 BRAM36, 1,197 URAM288, 10,848 DSP58, 32 GB HBM2e @ 819 GB/s, 4×200G QSFP56 / 800G aggregate network, PCIe Gen5 x8) — while remaining portable to AMD UltraScale+ (`xcup`) and open-source simulation/synthesis flows.

### Core Architectural Invariants
1. **Zero Host CPU in Steady State**: Network-to-compute, storage-to-compute, accelerator-to-accelerator DAGs, and shared virtual memory translations execute entirely on-FPGA without host PCIe interrupts or host driver round-trips.
2. **Unified Protection Domain (`pd_id`)**: Every memory access, DMA transfer, network queue, storage namespace, and hardware task carries a hardware-enforced 4-bit `pd_id` (16 concurrent hardware tenants) and 16-bit `asid`.
3. **Zero-Bubble Pipelined Handshakes**: Every inter-subsystem boundary terminates combinational `ready` paths using 2-entry skid buffers (`aether_skid_buf`) so timing closure scales cleanly to 350–500+ MHz.
4. **Honest Evidence Accounting**: Every reported metric carries an explicit Evidence Level (1 = Analytical, 2 = Functional Sim, 3 = Cycle-Accurate RTL Sim, 4 = Post-Synthesis `xcup`, 5 = Post-P&R, 6 = Physical FPGA, 7 = Independent Reproduction).

---

## 2. Subsystem Contracts

### Subsystem A — Aether-RV64 (FPGA-Native RISC-V Processor)
- **ISA**: RV64I + M (multiply/divide) + A (atomics) + C (compressed decode) + Zicsr + Zifencei + Privileged M/S/U modes + Sv39 MMU interface + Custom `X_AETHER` accelerator/scheduler extension (`opcode = 7'b0001011`, `custom-0`).
- **Pipeline**: FPGA-native dual-issue superscalar pipeline:
  - `IF1/IF2`: 64-bit aligned dual-instruction fetch + GShare (2048-entry BRAM PHT) + 256-entry BTB + 8-entry RAS.
  - `ID/RN`: Dual decode + scoreboard hazard tracker + branch target verification.
  - `IS/RR`: Banked FPGA-friendly Register File (32×64-bit, replicated LUTRAM/BRAM banks supporting 4R/2W without ASIC-style FF-mux explosion).
  - `EX`: Lane 0 (ALU0 + Branch + CSR + `X_AETHER` direct scheduler port), Lane 1 (ALU1 + DSP-mapped MulDiv + Load/Store Unit with store-to-load forwarding).
  - `WB/CMT`: In-order architectural commit with exact exception/trap precision and hardware performance counters (`mcycle`, `minstret`, `mhpmcounter3..6` for branch misses, dual-issue hits, LSU stalls, and accelerator launches).
- **`X_AETHER` Custom Extension (`custom-0`, `0x0B`)**:
  - `funct3 = 3'b000`: `aether.submit rd, rs1, rs2` — submits a task to Aether-Sched in **1 cycle** (`rs1` = packed `{engine_type, priority, dep_mask, tenant/flags}`, `rs2` = `{dst_va/arg}`, returns allocated `task_id` in `rd`).
  - `funct3 = 3'b001`: `aether.poll rd, rs1` — reads completion status bitmap / status of `task_id = rs1` in **1 cycle**.
  - `funct3 = 3'b010`: `aether.wait rd, rs1` — stalls lane cleanly until `task_id = rs1` completes, returning completion cycle count / result in `rd`.
  - `funct3 = 3'b011`: `aether.cap rd, rs1` — queries active protection domain capability mask from Aether-Hyp.

### Subsystem B — Aether-NIC (Programmable FPGA SmartNIC)
- **Datapath**: 512-bit AXI4-Stream (`64 bytes/beat`) cut-through pipeline.
  - At `390.625 MHz`: **200 Gbps** single-lane line rate (297.6 Mpps @ 64B frames, zero bubbles).
  - Dual-lane / 781 MHz (or 1024-bit @ 390.625 MHz): **400 Gbps** line rate.
- **Parser**: 2-cycle streaming L2 (Ethernet/VLAN/ARP), L3 (IPv4/IPv6 + IPv4 header checksum verify), L4 (UDP/TCP + RoCEv2 UDP port 4791 + Aether HW-RPC UDP port `0xAE00` / Market-Data UDP port `0xAE01` / CompStore SQL UDP port `0xAE02`).
- **Flow Classifier**: 64-entry programmable TCAM/CAM match-action table (`src_ip, dst_ip, l4_proto, dst_port, vlan_id` -> `action: DROP | HOST_DMA | NET2SCHED | STORAGE_BYPASS | FORWARD`, `pd_id`, `queue_id`, `engine_type`).
- **QoS Shaper**: Per-tenant token-bucket rate limiter (8 hardware queues) + strict/weighted arbitration + 64-bit nanosecond PTP hardware timestamping.
- **Direct Net→Sched Fast Path**: Extracts RPC/compute payload metadata directly into a 256-bit `task_desc_t` and dispatches to Aether-Sched without CPU intervention.

### Subsystem C — Aether-Sched (Hardware-Native Task Scheduler)
- **Task Table**: Parameterized `N_TASKS` (default 32/64 active slots in LUTRAM/FFs) storing `task_desc_t`, state (`FREE, WAITING, READY, RUNNING, DONE, CANCELLED`), `pd_id`, `engine_type`, `priority`, `deadline`, and `dep_mask[N_TASKS-1:0]`.
- **O(1) Dependency Wakeup Matrix**: On completion of `done_id`, every waiting slot clears bit `done_id` of its `dep_mask` in parallel; any slot whose remaining mask becomes `0` promotes to `READY` in the **same clock cycle**.
- **Multi-Lane Dispatch**: Up to `N_ENGINES` (6 heterogeneous engine lanes: CPU, AI/Vector, Crypto, Network, Storage, Financial/User) dispatched simultaneously using Priority + EDF (Earliest Deadline First) selection.
- **Nested & Accelerator-Generated Tasks**: Any engine can submit child tasks directly through the hardware submission arbiter.
- **Latency Target**: Ready-task dispatch in 1–2 cycles; full null-task launch-and-return in <10 cycles (<25 ns @ 400 MHz).

### Subsystem D — Aether-Hyp (FPGA Fabric Hypervisor)
- **Virtual FPGA Regions**: `N_SLOTS` (default 4) isolated tenant slots, each bound to a `pd_id` and capability bitmap (`CAP_MEM_R`, `CAP_MEM_W`, `CAP_NET_TX`, `CAP_NET_RX`, `CAP_STOR_R`, `CAP_STOR_W`, `CAP_SCHED_SUB`, `CAP_ACCEL_USE`).
- **Hardware Capability Firewall**: 1-cycle inline check on every DMA/memory/network/storage/scheduler request verifying `(pd_id active) && (capability bit set) && (addr within [base, limit]) && (quota remaining)`. Unauthorized transactions are dropped immediately, logged in fault CSRs, and raise a hypervisor management interrupt without stalling neighboring tenants.
- **PR Decoupler & State Scrubbing**: Per-slot handshake decoupler (`ISOLATE -> DRAIN -> ZEROIZE -> RECONFIG -> VERIFY_HASH -> ACTIVE`) enforcing zero stale-state leakage and SHA/HMAC bitstream tag validation before enabling a reconfigured slot.
- **Interrupt Virtualization**: Per-tenant token-bucket interrupt rate limiter preventing interrupt-flood DoS.

### Subsystem E — Aether-Store (Computational Storage Engine)
- **Autonomous NVMe Host Controller**: Hardware Submission Queue (SQ) & Completion Queue (CQ) manager (64-byte NVMe commands, up to 64/256 outstanding CIDs), PRP1/PRP2 scatter-gather DMA descriptor generator, per-tenant Namespace ACL (`ns_id` -> `pd_id` ownership check).
- **Wire-Speed 512-bit Inline Compute Pipeline**:
  - **SQL Predicate Filter**: Processes 8×64-bit records per cycle (25.6 GB/s @ 400 MHz per lane!), evaluating configurable `(col_idx, op ∈ {EQ, NE, LT, LE, GT, GE}, imm64)` predicates and compacting only matching rows to downstream memory/network.
  - **Hardware KV Lookup Engine**: BRAM-backed direct-mapped / 2-way hash table with inline key compare for near-storage O(1) key-value reads/updates.
  - **Inline Integrity**: Wire-speed CRC32C / XOR checksum verification.
- **Bypass Paths**: Direct Storage→Network (for CompStore Server Demo C) and Storage→Accelerator (for AI Model Streaming Demo B).

### Subsystem F — Aether-MMU (Hardware Memory Management Subsystem)
- **Translation Architecture**: RISC-V Sv39-compatible 3-level virtual-to-physical translation (39-bit VA -> 56-bit PA, supporting 4 KiB, 2 MiB, and 1 GiB pages) tagged with `(pd_id, asid)`.
- **TLB Hierarchy**:
  - Multi-lane L1 micro-TLBs (1-cycle hit, 1 translation/cycle/lane across CPU, SmartNIC, Storage, and Accelerators).
  - Shared L2 Set-Associative TLB (parameterized sets × ways, BRAM-backed, pseudo-LRU replacement).
- **Hardware Page Table Walker (PTW)**: Autonomous FSM traversing L2→L1→L0 PTEs in physical memory on TLB miss, checking `V, R, W, X, U, A, D` bits and `pd_id` isolation, raising precise page-fault reports on violation.
- **Invalidation**: Single-cycle `SFENCE.VMA` / `IOTINVAL` broadcast (global, by `asid`, by `pd_id`, or by `(asid, va)`) guaranteeing zero stale translations.
- **QoS Memory Arbiter**: Multi-channel HBM/DDR router with weighted deficit round-robin (WDRR) bandwidth reservation per `pd_id`.

---

## 3. Standardized Hardware Interfaces (`rtl/common/aether_pkg.sv`)

All subsystems exchange typed SystemVerilog packed structs over `valid/ready` channels:
- `task_desc_t` (256-bit): Hardware task descriptor shared across CPU (`X_AETHER`), SmartNIC (`net2sched`), Scheduler, Hypervisor, and Accelerators.
- `mem_req_t` / `mem_resp_t`: Virtual/physical memory request carrying `pd_id`, `asid`, `va/pa`, `len`, `wdata`, `wstrb`, `perm_op`.
- `axis512_t`: 512-bit streaming beat (`tdata[511:0]`, `tkeep[63:0]`, `tlast`, `tuser_pd_id[3:0]`, `tuser_meta`).
- `cap_entry_t`: Per-tenant capability & quota descriptor managed by Aether-Hyp.
