// Wide accumulator split into two halves so the carry chain stays short. The
// output lags by one clock and is always consistent.
module split_cnt #(
  parameter int WIDTH = 48,
  parameter int LOW   = 16,
  parameter int IW    = 1
) (
  input  logic             clk_i,
  input  logic             clear_i,
  input  logic             en_i,
  input  logic [IW-1:0]    inc_i,
  output logic [WIDTH-1:0] q_o
);

  logic [LOW-1:0]       lo, lo_q;
  logic                 carry;
  logic [WIDTH-LOW-1:0] hi;

  assign q_o = {hi, lo_q};

  always_ff @(posedge clk_i) begin
    if (clear_i) begin
      lo <= '0; lo_q <= '0; carry <= 1'b0; hi <= '0;
    end else begin
      {carry, lo} <= {1'b0, lo} + (en_i ? (LOW+1)'(inc_i) : '0);
      lo_q        <= lo;
      hi          <= hi + (WIDTH-LOW)'(carry);
    end
  end

endmodule
