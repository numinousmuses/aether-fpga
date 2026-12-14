# =============================================================================
# AMD Vivado / Versal Non-Project Batch Synthesis & Implementation Script
# Target: AMD Alveo V80 (xcv80-lsva4737-2MHP-e-S)
# =============================================================================
set part "xcv80-lsva4737-2MHP-e-S"
set top  "aether_soc_top"
set out  "../../build/vivado_v80"
file mkdir $out

# Read common & subsystem SystemVerilog
read_verilog -sv [glob ../../rtl/common/*.sv]
read_verilog -sv [glob ../../rtl/interconnect/*.sv]
read_verilog -sv [glob ../../rtl/cpu/*.sv]
read_verilog -sv [glob ../../rtl/smartnic/*.sv]
read_verilog -sv [glob ../../rtl/scheduler/*.sv]
read_verilog -sv [glob ../../rtl/hypervisor/*.sv]
read_verilog -sv [glob ../../rtl/storage/*.sv]
read_verilog -sv [glob ../../rtl/memory/*.sv]
read_verilog -sv [glob ../../accelerators/*/*.sv]
read_verilog -sv [glob ../../rtl/soc/*.sv]

read_xdc ./constraints.xdc

synth_design -top $top -part $part -directive PerformanceOptimized -retiming
report_utilization -hierarchical -file $out/post_synth_util.rpt
report_timing_summary -file $out/post_synth_timing.rpt
write_checkpoint -force $out/post_synth.dcp

opt_design -directive Explore
place_design -directive ExtraNetDelay_high
phys_opt_design -directive AggressiveExplore
route_design -directive AggressiveExplore
phys_opt_design -directive AggressiveExplore

report_utilization -hierarchical -file $out/post_route_util.rpt
report_timing_summary -delay_type max -report_unconstrained -max_paths 20 -file $out/post_route_timing.rpt
report_power -file $out/post_route_power.rpt
write_checkpoint -force $out/post_route.dcp
