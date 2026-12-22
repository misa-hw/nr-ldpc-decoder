# The enable of the gated clock must arrive before the edge enters the clock tree,
# so its register sits next to the buffer. Implementation only.
set_property LOC BUFGCTRL_X0Y0 [get_cells u_buf_dp]
set_property LOC SLICE_X53Y100 [get_cells u_bench/dp_ce_o_reg]
