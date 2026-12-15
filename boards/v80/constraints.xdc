# =============================================================================
# AMD Alveo V80 (xcv80-lsva4737-2MHP-e-S) Timing & Floorplan Constraints
# =============================================================================
# Target Clock Domains:
#   clk_core   : 400 MHz (2.500 ns) - CPU, Scheduler, Hypervisor, MMU, Accelerators
#   clk_net    : 390.625 MHz (2.560 ns) - 512-bit 200G / dual-lane 400G SmartNIC
#   clk_stor   : 350 MHz (2.857 ns) - PCIe Gen5 / NVMe Computational Storage
#   clk_hbm    : 450 MHz (2.222 ns) - HBM2e AXI channels
# =============================================================================

create_clock -name clk_core -period 2.500 [get_ports clk]
create_clock -name clk_net  -period 2.560 [get_ports clk_net]
create_clock -name clk_stor -period 2.857 [get_ports clk_stor]

# Asynchronous clock domain groups (crossed exclusively via aether_cdc_fifo)
set_clock_groups -asynchronous \
    -group [get_clocks clk_core] \
    -group [get_clocks clk_net] \
    -group [get_clocks clk_stor]

# Reset synchronizer false-path
set_false_path -from [get_ports rst_n]

# Versal SLR / Pblock floorplanning guidance (enabled in Vivado implementation)
# SLR0: Static Shell + Hypervisor Firewall + PCIe/NVMe + SmartNIC PHY
# SLR1: Aether-RV64 Cluster + Aether-Sched + Aether-MMU + HBM2e NoC entry
# SLR2: Dynamic Partial Reconfiguration (vFPGA Tenant Slots 0..3)
