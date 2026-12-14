# Multi-Tenant Security Architecture & Threat Model (`SECURITY.md`)

## 1. Security Goals

AETHER enforces hardware-rooted multi-tenant isolation across compute, memory, networking, storage, and task scheduling through **Subsystem D (Aether-Hyp)**:
1. **Unforgeable Protection Domain (`pd_id`) Tagging**: Tenant vFPGA slots never control their own `pd_id` wire; the static hypervisor shell stamps `pd_id` at the slot boundary.
2. **Inline 1-Cycle Capability Firewall**: Every memory, DMA, network TX/RX, storage namespace, and scheduler submission request is checked against the tenant's active status, capability bitmask, physical/virtual address window, and resource quota before crossing into shared subsystems.
3. **Fault Containment & Non-Blocking Isolation**: An adversarial or buggy tenant that issues illegal addresses, malformed packets, or stalls backpressure is clamped/quarantined in its slot without deadlocking neighboring tenants.
4. **Zero Stale State on Reconfiguration**: Teardown transitions through `ISOLATE → DRAIN → ZEROIZE → RECONFIG → VERIFY_HASH → ACTIVE`, scrubbing slot-local memories and invalidating all TLB entries tagged with the tenant's `pd_id` (`IOTINVAL_PD`).
5. **Interrupt-Flood Protection**: Per-tenant token-bucket interrupt rate limiting prevents denial of service against the management CPU.

## 2. Formally Verified Security Properties (`formal/hypervisor/`, `formal/memory/`)

- `P_ISO_DMA`: No memory or DMA transaction from `pd_id = A` can reach an address range or page table belonging to `pd_id = B` (`A != B`).
- `P_ISO_CAP`: No disabled tenant or tenant lacking `CAP_MEM_W / CAP_NET_TX / CAP_STOR_W / CAP_SCHED_SUB` can have a corresponding transaction accepted downstream.
- `P_NO_STALE_TLB`: Immediately following `IOTINVAL(pd_id)` or `SFENCE.VMA`, zero previously cached translations for that domain can hit in the TLB.
- `P_DECOUPLE_CLAMP`: While a vFPGA slot is in `ISOLATE / DRAIN / ZEROIZE / RECONFIG`, zero `valid` transactions escape the slot boundary.

## 3. Explicit Security Limitations & Non-Claims

We explicitly do **not** claim perfect isolation against every physical-layer adversary:
1. **Physical Side Channels (Power / Voltage / Thermal / Ring-Oscillator Crosstalk)**: Untrusted tenant bitstreams on shared FPGA fabric can construct ring oscillators or power-wasting circuits to induce voltage droop (e.g., FPGAhammer / long-wire crosstalk). Defending against arbitrary untrusted RTL requires bitstream static analysis (DRC/netlist checkers blocking combinational loops and high-toggle sensors) plus vendor bitstream encryption/signing (AMD Versal PLM/AES-GCM/RSA-4096) outside open RTL alone.
2. **Shared-Resource Timing Channels**: Shared HBM2e controllers, L2 TLB, and SmartNIC egress queues can leak coarse timing information unless partitioned spatially (strict QoS/TDMA bandwidth slices). Aether-MMU's WDRR QoS arbiter mitigates bandwidth starvation, not full constant-time covert channels.
3. **Cryptographic Root of Trust**: In simulation, bitstream authentication uses a deterministic hardware tag/hash verifier hook (`bitstream_hash_ok`); production Alveo V80 deployment binds this to the Versal PMC/PLM authenticated PDI loader.
