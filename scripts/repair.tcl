# Closes the last two of 219,687 setup paths of the released build by hand, 45 and 30 ps
# late after routing at 312.5 MHz. The names belong to the build of commit b4720c3.
# vivado -mode batch -source scripts/repair.tcl -tclargs OUT_DIR
lassign $argv out
set_param general.maxThreads 4
open_checkpoint $out/routed.dcp
proc wns {} { return [get_property SLACK [get_timing_paths -delay_type max]] }

# A LUT with a detour in its nets: route them again on their own until they are fast
set post u_bench/u_dec/g_slot[16].u_slot/u_post
set lut [get_cells -of_objects [get_pins -of_objects [get_nets "$post/g_q\[42\].q24\[42\]\[5\]_i_2__5_n_0"] -filter {DIRECTION==OUT}]]
set nets [get_nets -of_objects $lut -filter {TYPE==SIGNAL}]
for {set i 0} {$i < 4} {incr i} {
  route_design -unroute -nets $nets
  route_design -delay -nets $nets
  if {[get_property SLACK [get_timing_paths -delay_type max -through $nets]] > 0} break
}

# A register too far from its DSP block: move it next to it. The enable of the gated clock
# has the least time of all nets and keeps its route.
set_property IS_ROUTE_FIXED 1 [get_nets -of_objects [get_pins u_buf_dp/CE0]]
set ff [get_cells {u_bench/u_dec/g_slot[11].u_slot/g_std.g_sub[5].u_sub/p_q_reg_i_4__70_psdsp}]
route_design -unroute -nets [get_nets -of_objects $ff -filter {TYPE==SIGNAL}]
unplace_cell $ff
place_cell $ff SLICE_X56Y74/B5FF
route_design
if {[wns] < 0} { phys_opt_design -directive AggressiveExplore }
puts "WNS [wns]"
write_checkpoint -force $out/routed.dcp
