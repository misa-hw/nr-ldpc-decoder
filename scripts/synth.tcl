# Synthesis in one process, needs about 4 GB
# vivado -mode batch -source scripts/synth.tcl -tclargs LANES CORE_MHZ OUT_DIR
lassign $argv lanes mhz out
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7a100tfgg676-1
set_param general.maxThreads 1
file mkdir $out

create_project -in_memory -part $part
set_property target_language Verilog [current_project]
set_property default_lib work [current_project]
set_property XPM_LIBRARIES {XPM_CDC XPM_MEMORY} [current_project]
read_verilog -sv [lsort [glob $root/rtl/*/*.sv]]

set ip_dir [file normalize $out]/ip
file delete -force $ip_dir
file mkdir $ip_dir
source $root/scripts/clock_ip.tcl
make_clock_ip $ip_dir $mhz
synth_ip [get_ips clk_wiz_core]

# The bitstream carries the commit it was built from
set build_id [format %08x [expr {("0x[exec git -C $root rev-parse --short=7 HEAD]" & 0xfffffff) \
  | ([exec git -C $root status --porcelain -- $root/rtl $root/constraints $root/scripts] ne "" ? 0x80000000 : 0)}]]
puts "Build $build_id"
read_xdc [lsort [glob $root/constraints/*.xdc]]
synth_design -top ldpc_top -part $part -verilog_define LANES=$lanes -verilog_define BUILD_ID=$build_id \
  -directive PerformanceOptimized -resource_sharing off -keep_equivalent_registers -control_set_opt_threshold 16 \
  -shreg_min_size 5 -flatten_hierarchy rebuilt
write_checkpoint -force $out/synth.dcp
report_utilization -file $out/synth_utilization.rpt
report_utilization -hierarchical -hierarchical_depth 5 -file $out/synth_hierarchy.rpt
report_timing_summary -max_paths 20 -file $out/synth_timing.rpt
