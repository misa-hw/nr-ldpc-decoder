# Place and route a synthesised design
# vivado -mode batch -source scripts/impl.tcl -tclargs OUT_DIR [PLACE_DIRECTIVE] [ROUTE_DIRECTIVE]
lassign $argv out place route
if {$place eq ""} { set place Explore }
if {$route eq ""} { set route Explore }
set_param general.maxThreads 4

open_checkpoint $out/synth.dcp
read_xdc [glob [file dirname [file normalize [info script]]]/../constraints/impl/*.xdc]
opt_design -directive Explore
place_design -directive $place
phys_opt_design -directive AggressiveExplore
report_timing_summary -max_paths 20 -file $out/place_timing.rpt
route_design -directive $route
phys_opt_design -directive AggressiveExplore
write_checkpoint -force $out/routed.dcp

report_timing_summary -max_paths 20 -report_unconstrained -file $out/timing.rpt
report_timing -max_paths 60 -nworst 1 -unique_pins -file $out/worst.rpt
report_utilization -file $out/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 5 -file $out/hierarchy.rpt
report_cdc -details -file $out/cdc.rpt
report_clock_interaction -file $out/clock_interaction.rpt
report_methodology -file $out/methodology.rpt
report_drc -file $out/drc.rpt
report_design_analysis -congestion -file $out/congestion.rpt
report_power -file $out/power.rpt

set wns [get_property SLACK [get_timing_paths -delay_type max]]
set whs [get_property SLACK [get_timing_paths -delay_type min]]
puts "WNS $wns WHS $whs"
write_bitstream -force $out/ldpc_top.bit
if {$wns < 0 || $whs < 0} { error "timing not met" }
