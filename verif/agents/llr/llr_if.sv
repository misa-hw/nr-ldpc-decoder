interface llr_if (input logic clk);
  import nr_pkg::*;
  logic            rst_n;
  logic            valid;
  logic            ready;
  logic [P*MB-1:0] data;
  logic [5:0]      iters;
  logic            early;
endinterface
