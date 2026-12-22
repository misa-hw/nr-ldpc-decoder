interface llr_if (input logic clk);
  import nr_pkg::*;
  logic            rst_n;
  logic            valid;
  logic            ready;
  logic [P*MB-1:0] data;
  logic [5:0]      iters;
  logic            early;

  // Iterations finished since reset
  logic iter;
  int   iter_cnt;
  always_ff @(posedge clk)
    if (!rst_n)    iter_cnt <= 0;
    else if (iter) iter_cnt <= iter_cnt + 1;
endinterface
