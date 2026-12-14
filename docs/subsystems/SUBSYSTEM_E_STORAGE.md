# Subsystem E: Aether-Store Computational Storage Engine

## Architectural Thesis
Routing raw multi-GB/s NVMe data streams through PCIe and host DRAM for database filtering, KV lookups, or AI model loading saturates host memory bandwidth and burns CPU cores.

**Aether-Store** combines:
1. **Autonomous Hardware NVMe Host Controller (`aether_nvme_ctrl.sv`)**: Builds standard 64-byte NVMe 2.0 SQEs (`OPC`, `CID`, `NSID`, `PRP1`, `PRP2`, `SLBA`, `NLB`), enforces per-tenant Namespace ACLs, and separates hardware controller overhead (`1 cycle`) from physical SSD NAND media latency.
2. **Wire-Speed 512-bit Inline SQL Predicate Filter (`aether_sql_filter.sv`)**: Evaluates 8 × 64-bit records/cycle (25.6 GB/s @ 400 MHz per lane), compacting matching rows before data ever hits DRAM or the network — cutting egress traffic by up to 20× at 5% selectivity.
3. **Multi-Tenant Hardware KV Index (`aether_kv_engine.sv`)**: Single-cycle BRAM hash table with `pd_id` isolation for near-storage metadata and key-value queries.
