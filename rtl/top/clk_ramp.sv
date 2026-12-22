// Clock enable for the data path. Going from idle to full load at once is a step of
// about 7 A, too fast for the board's regulator: the core voltage dips and bits flip.
// So the clock starts at 1/8 of its rate and speeds up or down in 56 small steps.
module clk_ramp #(
  parameter int STEP = 12                  // log2 of the clocks between two steps
) (
  input  logic clk_i,
  input  logic rst_n_i,
  input  logic on_i,                       // clock wanted at all
  input  logic slow_i,                     // go down to 1/8, otherwise up to full rate
  output logic low_o,                      // at 1/8
  output logic ce_o
);

  logic [STEP-1:0] div = '0;              // never reset, simulation needs a start value
  logic            tick;
  logic [6:0]      rate;                   // 8 to 64 of 64 clocks
  logic [6:0]      acc;

  always_ff @(posedge clk_i) begin
    div  <= div + 1'b1;
    tick <= div == '1;
    if (tick) begin
      if (slow_i)            rate <= (rate == 7'd8)  ? rate : rate - 1'b1;
      else if (!rate[6])     rate <= rate + 1'b1;
    end
    low_o <= rate == 7'd8;
    acc   <= {1'b0, acc[5:0]} + rate;
    ce_o  <= acc[6];
    if (!on_i || !rst_n_i) begin
      rate <= 7'd8;
      acc  <= '0;
      ce_o <= 1'b0;
    end
  end

endmodule
