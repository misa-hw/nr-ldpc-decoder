# Enable of the gated data path clock, implementation only. Its register runs on
# clk_early, whose edges come 1/8 period before those of the core clock, and sits
# next to the buffer. A value launched at 7/8 of period n is for the edge at the end
# of period n+1, not for the one 1/8 period later. Hold stays checked against that one.
set_property LOC BUFGCTRL_X0Y0 [get_cells u_buf_dp]
set_property LOC SLICE_X53Y100 [get_cells dp_ce_q_reg]
set_multicycle_path 2 -setup -to [get_pins u_buf_dp/CE0]
