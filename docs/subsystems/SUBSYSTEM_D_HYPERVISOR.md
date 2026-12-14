# Subsystem D: Aether-Hyp FPGA Fabric Hypervisor

## Architectural Thesis
Multi-tenant FPGA shells (Coyote v2, AmorphOS, microShell) typically depend on host-side drivers to enforce permissions and orchestrate reconfiguration. **Aether-Hyp** embeds hardware-enforced protection domains (`pd_id`) directly in the static shell:
1. **Unforgeable `pd_id` Stamping & PR Decoupling (`aether_pr_decoupler.sv`)**: Static shell overwrites every transaction's `pd_id` at the slot boundary and enforces `ISOLATE → DRAIN → ZEROIZE (+ IOTINVAL_PD) → RECONFIG → VERIFY_TAG → ACTIVE`.
2. **Inline 1-Cycle Capability Firewall (`aether_hyp_firewall.sv`)**: Enforces active status, capability bitmasks, memory window bounds, and transaction quotas with **0 cycles of added steady-state latency** on authorized transfers — formally proved via SymbiYosys + Z3 (`formal/hypervisor/hyp_firewall.sby`).
3. **Interrupt Flood Limiter (`aether_irq_virt.sv`)**: Throttles runaway tenant IRQs without dropping healthy neighbor tenants.
4. **Rust Memory-Safe Control Plane (`software/runtime/rust/`)**: Manages tenant registration, capability minting, attestation checks, and audit logs.
