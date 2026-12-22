# Clears the FPGA (it reloads whatever is in the flash) and shows the temperature
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices xc7a100t*] 0]
current_hw_device $dev
catch {boot_hw_device -disable_done_check $dev}
after 2000
refresh_hw_device -update_hw_probes false $dev
foreach i {1 2 3} {
  refresh_hw_sysmon [lindex [get_hw_sysmons] 0]
  puts "TEMP [get_property TEMPERATURE [lindex [get_hw_sysmons] 0]]"
  after 4000
}
close_hw_target
disconnect_hw_server
