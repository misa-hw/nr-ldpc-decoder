module tb_dec;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import nr_pkg::*;
  import nr_tb_pkg::*;

  logic clk = 1'b0;
  always #2 clk = ~clk;

  llr_if  llr (.clk);
  bits_if bits (.clk);

  ldpc_decoder dut (
    .clk_i(clk), .rst_n_i(llr.rst_n), .iters_i(llr.iters), .stop_i(llr.early), .iter_o(llr.iter),
    .valid_i(llr.valid), .ready_o(llr.ready), .data_i(llr.data),
    .valid_o(bits.valid), .data_o(bits.data)
  );

  // The schedule must never read a value that is still on its way through the pipeline
  localparam int C_WR = 5 + dut.CI + CNU_LAT + dut.CB + 6;
  initial assert (C_WR < (FRAMES - 1) * W) else $fatal(1, "pipeline longer than the frame interleave");

  // Once a frame starts it occupies its position every FRAMES*W clocks
  property p_no_stall;
    @(posedge clk) disable iff (!llr.rst_n)
    dut.ctl[0].valid && !(dut.ctl[0].last && dut.ctl[0].step == 2'd3) |-> ##(FRAMES * W) dut.ctl[0].valid;
  endproperty
  a_no_stall: assert property (p_no_stall) else `uvm_error("STALL", "a frame lost its place in the pipeline")

  initial begin
    llr.rst_n = 1'b0;
    llr.valid = 1'b0;
    llr.iters = 6'd10;
    llr.early = 1'b0;
    uvm_config_db#(virtual llr_if)::set(null, "*", "vif", llr);
    uvm_config_db#(virtual bits_if)::set(null, "*bits*", "vif", bits);
    run_test();
  end
endmodule
