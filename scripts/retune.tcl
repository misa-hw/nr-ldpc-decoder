# Set the core clock of a routed design to MHZ without moving anything, check timing
# again at that clock and write the bitstream and all reports.
# vivado -mode batch -source scripts/retune.tcl -tclargs OUT_DIR MHZ
lassign $argv out mhz
open_checkpoint $out/routed.dcp
set mmcm [get_cells u_clk/inst/mmcm_adv_inst]
set div [get_property CLKOUT1_DIVIDE $mmcm]
set mult [expr {$mhz * $div / 50.0}]
if {abs($mult * 8 - round($mult * 8)) > 1e-6 || $mult * 50 > 1200 || $mult * 50 < 600} { error "the MMCM cannot make $mhz MHz" }
set_property CLKFBOUT_MULT_F $mult $mmcm
set_property CLKOUT0_DIVIDE_F $mult $mmcm
foreach c [get_clocks -of_objects [get_pins u_buf_core/O]] { puts "Core clock now [get_property PERIOD $c] ns" }
write_checkpoint -force $out/final.dcp
source [file dirname [file normalize [info script]]]/reports.tcl
