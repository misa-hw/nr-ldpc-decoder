// Stands in for the generated clock IP: same ports, frequencies and phase
module clk_wiz_core (
  input  logic clk_in1,
  input  logic reset,
  output logic clk_host,
  output logic clk_core,
  output logic clk_early,
  output logic locked
);
  timeunit 1ns; timeprecision 1ps;
  localparam realtime T = 3.200;

  assign clk_host = clk_in1;
  initial begin
    clk_core = 1'b0; clk_early = 1'b0; locked = 1'b0;
    #200 locked = !reset;
  end
  initial begin
    #(T / 8);
    forever #(T / 2) clk_core = !clk_core;
  end
  initial forever #(T / 2) clk_early = !clk_early;
endmodule
