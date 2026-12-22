# Host and core clock from the 50 MHz crystal, shared by the project and the batch build.
# The core clock leaves without a buffer: ldpc_top drives its plain and gated copy from it.
proc make_clock_ip {dir mhz} {
  create_ip -name clk_wiz -vendor xilinx.com -library ip -module_name clk_wiz_core -dir $dir
  set_property -dict [list \
    CONFIG.PRIM_IN_FREQ               50.000 \
    CONFIG.CLK_OUT1_PORT              clk_host \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ 50.000 \
    CONFIG.CLKOUT2_USED               true \
    CONFIG.CLK_OUT2_PORT              clk_core \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ $mhz \
    CONFIG.CLKOUT2_DRIVES             No_buffer \
    CONFIG.USE_LOCKED                 true \
    CONFIG.RESET_TYPE                 ACTIVE_HIGH \
  ] [get_ips clk_wiz_core]
  generate_target all [get_ips clk_wiz_core]
}
