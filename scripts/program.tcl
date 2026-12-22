# vivado -mode batch -source scripts/program.tcl [-tclargs bitfile]
set root [file normalize [file join [file dirname [info script]] ..]]
set bit [expr {[llength $argv] ? [lindex $argv 0] : "$root/build/ldpc_top.bit"}]
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices xc7a100t*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
close_hw_target
disconnect_hw_server
