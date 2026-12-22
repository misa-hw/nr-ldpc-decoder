# vivado -mode batch -source scripts/build.tcl [-tclargs jobs]
set root [file normalize [file join [file dirname [info script]] ..]]
set jobs [expr {[llength $argv] ? [lindex $argv 0] : 2}]
set_param general.maxThreads 4
open_project $root/vivado/nr_ldpc.xpr

reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs $jobs
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "implementation failed" }

open_run impl_1
set out $root/build
file mkdir $out
report_timing_summary -max_paths 20 -file $out/timing.rpt
report_timing -max_paths 60 -nworst 1 -unique_pins -file $out/worst.rpt
report_utilization -file $out/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 5 -file $out/hierarchy.rpt
report_cdc -details -file $out/cdc.rpt
report_clock_interaction -file $out/clock_interaction.rpt
report_methodology -file $out/methodology.rpt
report_design_analysis -congestion -file $out/congestion.rpt
report_power -file $out/power.rpt
file copy -force [get_property DIRECTORY [get_runs impl_1]]/ldpc_top.bit $out/ldpc_top.bit

set wns [get_property SLACK [get_timing_paths -delay_type max]]
set whs [get_property SLACK [get_timing_paths -delay_type min]]
puts "WNS $wns WHS $whs"
if {$wns < 0 || $whs < 0} { error "timing not met" }
