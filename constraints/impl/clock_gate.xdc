# The enable of the gated clock must arrive before the edge enters the clock tree,
# so its register sits next to the buffer. Implementation only.
set_property LOC BUFGCTRL_X0Y0 [get_cells u_clk/inst/clkout3_buf]
set_property LOC SLICE_X52Y90 [get_cells u_bench/dp_ce_o_reg]
