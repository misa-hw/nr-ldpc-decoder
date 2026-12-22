# Reports and bitstream of the open routed design, into $out
report_timing_summary -max_paths 20 -report_unconstrained -file $out/timing.rpt
report_timing -max_paths 60 -nworst 1 -unique_pins -file $out/worst.rpt
report_utilization -file $out/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 5 -file $out/hierarchy.rpt
report_cdc -details -file $out/cdc.rpt
report_clock_interaction -file $out/clock_interaction.rpt
report_methodology -file $out/methodology.rpt
report_drc -file $out/drc.rpt
report_design_analysis -congestion -file $out/congestion.rpt
# The board as it is: no heat sink, no fan
set_operating_conditions -ambient_temp 25 -airflow 0 -heatsink none -board small -board_layers 4to7
report_power -file $out/power.rpt

set wns [get_property SLACK [get_timing_paths -delay_type max]]
set whs [get_property SLACK [get_timing_paths -delay_type min]]
puts "WNS $wns WHS $whs"
if {$wns < 0 || $whs < 0} { error "timing not met, no bitstream" }
write_bitstream -force $out/ldpc_top.bit
