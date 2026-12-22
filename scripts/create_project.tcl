# vivado -mode batch -source scripts/create_project.tcl -tclargs LANES CORE_MHZ
set root [file normalize [file join [file dirname [info script]] ..]]
set lanes [expr {[llength $argv] > 0 ? [lindex $argv 0] : 48}]
set mhz   [expr {[llength $argv] > 1 ? [lindex $argv 1] : 200}]
set proj_dir $root/vivado

create_project nr_ldpc $proj_dir -part xc7a100tfgg676-1 -force
set_property target_language Verilog [current_project]
set_property default_lib work [current_project]

add_files -norecurse [lsort [glob $root/rtl/*/*.sv]]
set_property top ldpc_top [get_filesets sources_1]
set_property verilog_define LANES=$lanes [get_filesets sources_1]
add_files -fileset constrs_1 -norecurse [lsort [glob $root/constraints/*.xdc]]

file mkdir $proj_dir/ip
create_ip -name clk_wiz -vendor xilinx.com -library ip -module_name clk_wiz_core -dir $proj_dir/ip
set_property -dict [list \
  CONFIG.PRIM_IN_FREQ               50.000 \
  CONFIG.CLK_OUT1_PORT              clk_core \
  CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $mhz \
  CONFIG.CLKOUT2_USED               true \
  CONFIG.CLK_OUT2_PORT              clk_host \
  CONFIG.CLKOUT2_REQUESTED_OUT_FREQ 50.000 \
  CONFIG.USE_LOCKED                 true \
  CONFIG.RESET_TYPE                 ACTIVE_HIGH \
] [get_ips clk_wiz_core]
generate_target all [get_ips]
create_ip_run [get_ips]

set_property strategy Flow_PerfOptimized_high [get_runs synth_1]
set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
puts "Project created: $proj_dir/nr_ldpc.xpr (P=$lanes, $mhz MHz)"
