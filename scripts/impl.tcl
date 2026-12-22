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
# The clock enable has the least time of all nets: route it first
route_design -delay -nets [get_nets -of_objects [get_pins u_buf_dp/CE0]]
route_design -directive $route
phys_opt_design -directive AggressiveExplore
write_checkpoint -force $out/routed.dcp

source [file dirname [file normalize [info script]]]/reports.tcl
