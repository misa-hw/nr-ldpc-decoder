// The whole FPGA from the oscillator to the serial port, with the vendor models of the
// ADC, the clock buffers and the synchronisers
module tb_chip;
  timeunit 1ns; timeprecision 1ps;
  import uvm_pkg::*;
  import chip_tb_pkg::*;

  logic clk50 = 1'b0;
  always #10 clk50 = !clk50;

  uart_if  uart ();
  probe_if probe ();
  logic [1:0] led;

  ldpc_top dut (.clk50_i(clk50), .uart_rx_i(uart.rx), .uart_tx_o(uart.tx), .led_o(led));
  defparam dut.u_bench.RAMP = 3;
  defparam dut.u_bench.NEAR = 8;
  // 45 C and 0.97 V, then too hot after 14 ms
  defparam dut.u_xadc.u_xadc.SIM_MONITOR_FILE = "xadc.txt";

  assign probe.clk_dp = dut.clk_dp;
  assign probe.clk_core = dut.clk_core;
  assign probe.hot    = dut.hot;
  always @(probe.sensor_off)
    if (probe.sensor_off) force dut.u_xadc.drdy = 1'b0;
    else                  release dut.u_xadc.drdy;

  initial begin
    uvm_config_db#(virtual uart_if)::set(null, "*", "uart", uart);
    uvm_config_db#(virtual probe_if)::set(null, "*", "probe", probe);
    run_test();
  end
endmodule
