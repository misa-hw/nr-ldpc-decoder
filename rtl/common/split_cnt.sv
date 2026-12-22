// Wide accumulator in 12-bit pieces with registered carries. The output lags by a
// few clocks and is always consistent.
module split_cnt #(
  parameter int WIDTH = 48,            // multiple of 12
  parameter int IW    = 1
) (
  input  logic             clk_i,
  input  logic             clear_i,
  input  logic             en_i,
  input  logic [IW-1:0]    inc_i,
  output logic [WIDTH-1:0] q_o
);

  localparam int N = WIDTH / 12;

  logic [11:0] inc, sum [N];
  logic        carry [N];

  always_ff @(posedge clk_i) begin
    inc <= en_i ? 12'(inc_i) : '0;
    {carry[0], sum[0]} <= {1'b0, sum[0]} + {1'b0, inc};
    for (int i = 1; i < N; i++) {carry[i], sum[i]} <= {1'b0, sum[i]} + 13'(carry[i-1]);
    if (clear_i) begin
      inc <= '0;
      for (int i = 0; i < N; i++) begin
        sum[i] <= '0; carry[i] <= 1'b0;
      end
    end
  end

  // Line the pieces up again
  for (genvar i = 0; i < N; i++) begin : g_out
    logic [11:0] d [N-i];
    always_ff @(posedge clk_i) begin
      d[0] <= sum[i];
      for (int k = 1; k < N-i; k++) d[k] <= d[k-1];
      if (clear_i) for (int k = 0; k < N-i; k++) d[k] <= '0;
    end
    assign q_o[12*i +: 12] = d[N-i-1];
  end

endmodule
