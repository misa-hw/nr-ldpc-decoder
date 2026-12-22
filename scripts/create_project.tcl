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
add_files -fileset constrs_1 -norecurse [lsort [glob $root/constraints/*.xdc $root/constraints/impl/*.xdc]]
set_property used_in_synthesis false [get_files $root/constraints/impl/*.xdc]

file mkdir $proj_dir/ip
source $root/scripts/clock_ip.tcl
make_clock_ip $proj_dir/ip $mhz
create_ip_run [get_ips]

# Same settings as synth.tcl. One thread, more need too much memory for this design
set_property STEPS.SYNTH_DESIGN.TCL.PRE $root/scripts/one_thread.tcl [get_runs synth_1]
set_property -dict {
  STEPS.SYNTH_DESIGN.ARGS.DIRECTIVE                  PerformanceOptimized
  STEPS.SYNTH_DESIGN.ARGS.RESOURCE_SHARING           off
  STEPS.SYNTH_DESIGN.ARGS.KEEP_EQUIVALENT_REGISTERS  true
  STEPS.SYNTH_DESIGN.ARGS.CONTROL_SET_OPT_THRESHOLD  16
  STEPS.SYNTH_DESIGN.ARGS.SHREG_MIN_SIZE             5
  STEPS.SYNTH_DESIGN.ARGS.FLATTEN_HIERARCHY          rebuilt
} [get_runs synth_1]
set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
puts "Project created: $proj_dir/nr_ldpc.xpr (P=$lanes, $mhz MHz)"
