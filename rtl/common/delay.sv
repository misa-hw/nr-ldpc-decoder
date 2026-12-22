// N-clock delay line, maps to SRLs.
module delay #(
  parameter int WIDTH = 8,
  parameter int N     = 4
) (
  input  logic             clk_i,
  input  logic [WIDTH-1:0] d_i,
  output logic [WIDTH-1:0] q_o
);

  logic [WIDTH-1:0] sr [N];

  always_ff @(posedge clk_i) begin
    sr[0] <= d_i;
    for (int i = 1; i < N; i++) sr[i] <= sr[i-1];
  end
  assign q_o = sr[N-1];

endmodule
