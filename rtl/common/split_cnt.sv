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

  logic [11:0] inc;
  always_ff @(posedge clk_i) inc <= (en_i && !clear_i) ? 12'(inc_i) : '0;

  for (genvar i = 0; i < N; i++) begin : g_part
    logic [11:0] sum, add;
    logic        carry;
    logic [11:0] d [N-i];              // lines the pieces up again

    if (i == 0) begin : g_lsb
      assign add = inc;
    end else begin : g_msb
      assign add = 12'(g_part[i-1].carry);
    end

    always_ff @(posedge clk_i)
      if (clear_i) {carry, sum} <= '0;
      else         {carry, sum} <= {1'b0, sum} + {1'b0, add};

    for (genvar k = 0; k < N-i; k++) begin : g_d
      always_ff @(posedge clk_i)
        if (clear_i) d[k] <= '0;
        else         d[k] <= (k == 0) ? sum : d[(k == 0) ? 0 : k-1];
    end
    assign q_o[12*i +: 12] = d[N-i-1];
  end

endmodule
