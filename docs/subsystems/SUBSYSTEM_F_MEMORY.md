# Subsystem F: Aether-MMU Hardware Memory Management Subsystem

## Architectural Thesis
Shared Virtual Memory (SVM) across CPU cores, SmartNIC, Storage, and vFPGA accelerators fails if every TLB miss traps to a host OS or if translations are serialized through a single narrow IOMMU port.

**Aether-MMU** provides:
1. **Multi-Lane L1 Sv39 TLBs (`aether_tlb.sv`)**: 4 parallel translation lanes delivering **1 translation/cycle/lane** (1.6 billion translations/s @ 400 MHz), supporting 4 KiB, 2 MiB megapages, and 1 GiB gigapages with strict `(pd_id, asid)` tagging and single-cycle `SFENCE.VMA` / `IOTINVAL_PD` invalidation (formally proved via SymbiYosys + Z3).
2. **Autonomous 3-Level RISC-V Sv39 Hardware PTW (`aether_ptw.sv`)**: Traverses L2 → L1 → L0 page tables in physical memory without host traps, checks superpage alignment and R/W/X permissions, and broadcasts refills for shared SVM coherence.
3. **QoS Memory Bandwidth Arbiter (`aether_mem_qos.sv`)**: Enforces per-lane weighted deficit round-robin access to backing HBM2e/DDR channels.
