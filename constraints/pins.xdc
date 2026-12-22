# QMTech Wukong V3, xc7a100tfgg676-1
set_property -dict {PACKAGE_PIN M21 IOSTANDARD LVCMOS33} [get_ports clk50_i]
set_property -dict {PACKAGE_PIN G21 IOSTANDARD LVCMOS33} [get_ports {led_o[0]}]
set_property -dict {PACKAGE_PIN G20 IOSTANDARD LVCMOS33} [get_ports {led_o[1]}]

# CH340N
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports uart_tx_o]
set_property -dict {PACKAGE_PIN F3 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports uart_rx_i]

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
set_property BITSTREAM.CONFIG.OVERTEMPPOWERDOWN ENABLE [current_design]
