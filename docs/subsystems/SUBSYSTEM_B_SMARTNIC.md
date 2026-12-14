# Subsystem B: Aether-NIC Programmable 512-bit SmartNIC

## Architectural Thesis
Open-source FPGA NICs like Corundum and OpenNIC optimize PCIe DMA ring delivery to a host CPU, leaving the host CPU on the critical path of every RPC, market tick, or storage request.

**Aether-NIC** implements a 512-bit (`64 B/beat`) cut-through streaming datapath (200 Gbps @ 390.625 MHz per lane, scaling to 400G/800G across multi-lane Alveo V80 ports) that parses, classifies, enforces per-tenant QoS, and dispatches work **directly into the hardware task scheduler** in 3 cycles (~7.7 ns @ 390.625 MHz) with zero host involvement:

1. **Cut-Through L2/L3/L4 Parser (`aether_pkt_parser.sv`)**: 1-cycle registered parse of Ethernet, 802.1Q VLAN, IPv4 (with hardware 16-bit 1's-complement checksum verification), UDP, TCP, RoCEv2, and malformed-frame detection at 1 beat/cycle.
2. **Match-Action Flow Classifier & RSS (`aether_flow_classifier.sv`)**: Parallel 16-rule programmable match-action table (`dst_ip`, `dst_port`, `vlan_id` -> `action`, `pd_id`, `engine_type`) + 8-queue RSS hash.
3. **Per-Tenant Token-Bucket QoS & PTP Timer (`aether_qos_shaper.sv`)**: Independent rate limiters per queue + 64-bit hardware nanosecond/cycle timestamping.
4. **Direct Net2Sched Engine (`aether_net2sched.sv`)**: Synthesizes 256-bit `task_desc_t` directly from incoming UDP HW-RPC / Market-Data / SQL-Query frames.
5. **Autonomous Hardware TX Reply Builder (`aether_nic_top.sv`)**: Encapsulates accelerator/storage completion results into valid Ethernet+IPv4+UDP reply frames without touching host memory.
