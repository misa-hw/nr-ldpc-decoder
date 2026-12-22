# vivado -mode batch -source scripts/program.tcl -tclargs BITFILE
set bit [lindex $argv 0]
if {![file exists $bit]} { error "no bitstream at $bit" }
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices xc7a100t*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
close_hw_target
disconnect_hw_server
