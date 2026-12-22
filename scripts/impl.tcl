# Place and route a synthesised design. retune.tcl then sets the final clock.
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
phys_opt_design -directive AlternateReplication
phys_opt_design -directive AggressiveExplore
report_timing_summary -max_paths 20 -file $out/place_timing.rpt
# The clock enable has the least time of all nets: route it first
route_design -delay -nets [get_nets -of_objects [get_pins u_buf_dp/CE0]]
route_design -directive $route
phys_opt_design -directive AggressiveExplore
write_checkpoint -force $out/routed.dcp

report_timing_summary -max_paths 20 -file $out/route_timing.rpt
report_timing -max_paths 60 -nworst 1 -unique_pins -file $out/worst.rpt
puts "WNS [get_property SLACK [get_timing_paths -delay_type max]] at the clock of the synthesis"
