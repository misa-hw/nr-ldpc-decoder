# Core clock and its gated copy from the 50 MHz crystal, shared by the project and the batch build
proc make_clock_ip {dir mhz} {
  create_ip -name clk_wiz -vendor xilinx.com -library ip -module_name clk_wiz_core -dir $dir
  set_property -dict [list \
    CONFIG.PRIM_IN_FREQ               50.000 \
    CONFIG.CLK_OUT1_PORT              clk_core \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $mhz \
    CONFIG.CLKOUT2_USED               true \
    CONFIG.CLK_OUT2_PORT              clk_host \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ 50.000 \
    CONFIG.CLKOUT3_USED               true \
    CONFIG.CLK_OUT3_PORT              clk_dp \
    CONFIG.CLKOUT3_REQUESTED_OUT_FREQ $mhz \
    CONFIG.CLKOUT3_DRIVES             BUFGCE \
    CONFIG.USE_LOCKED                 true \
    CONFIG.RESET_TYPE                 ACTIVE_HIGH \
  ] [get_ips clk_wiz_core]
  generate_target all [get_ips clk_wiz_core]
}
