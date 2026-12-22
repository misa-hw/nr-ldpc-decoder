# clk50_i is constrained by the clocking wizard. The host and core clocks only meet
# in XPM synchronizers, which bring their own constraints.
set_false_path -from [get_ports uart_rx_i]
set_false_path -to [get_ports {uart_tx_o led_o[*]}]
