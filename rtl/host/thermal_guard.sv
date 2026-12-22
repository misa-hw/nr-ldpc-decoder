// The board has no heat sink. Above the limit the data path clock is slowed down and
// stopped until the die has cooled by a few degrees; the pause is counted. Without a
// valid temperature the chip counts as hot.
module thermal_guard #(
  parameter logic [15:0] HYST = 16'd520          // 4 C in ADC steps
) (
  input  logic        clk_i,
  input  logic        rst_n_i,
  input  logic [15:0] temp_i,
  input  logic        we_i,
  input  logic [15:0] limit_i,
  output logic [15:0] limit_o,
  output logic        hot_o
);

  // Never above 85 C, the end of the commercial range
  localparam logic [15:0] T80 = 16'd45923, T85 = 16'd46573;

  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      limit_o <= T80;
      hot_o   <= 1'b1;
    end else begin
      if (we_i) limit_o <= (limit_i > T85) ? T85 : limit_i;
      if (temp_i == '0 || temp_i >= limit_o)            hot_o <= 1'b1;
      else if (temp_i < limit_o - HYST) hot_o <= 1'b0;
    end
  end

endmodule
