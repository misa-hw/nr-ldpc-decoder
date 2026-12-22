// What the serial port can not show: how fast the gated clock runs, and a way to silence
// the temperature sensor
interface probe_if;
  logic clk_dp, clk_core, hot;
  int unsigned edges = 0;
  int unsigned most = 0;             // most edges in 64 core clocks: 64 at full rate
  int unsigned n = 0, from = 0;
  bit sensor_off = 1'b0;
  always @(posedge clk_dp) edges++;
  always @(negedge clk_core) begin
    n++;
    if (n % 64 == 0) begin
      if (edges - from > most) most = edges - from;
      from = edges;
    end
  end
endinterface
