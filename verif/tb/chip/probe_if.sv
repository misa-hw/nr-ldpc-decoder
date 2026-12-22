// What the serial port can not show: edges of the gated clock, and a way to silence
// the temperature sensor
interface probe_if;
  logic clk_dp, hot;
  int unsigned edges = 0;
  bit sensor_off = 1'b0;
  always @(posedge clk_dp) edges++;
endinterface
