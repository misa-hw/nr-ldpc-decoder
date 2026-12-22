// Number of ones in a P-bit word, 4 clocks later.
module popcount
  import nr_pkg::*;
(
  input  logic         clk_i,
  input  logic         valid_i,
  input  logic [P-1:0] bits_i,
  output logic         valid_o,
  output logic [6:0]   count_o
);

  localparam int G1 = (P + 5) / 6, G2 = (G1 + 1) / 2, G3 = (G2 + 1) / 2;

  logic [2:0] s1 [G1];
  logic [3:0] s2 [G2];
  logic [4:0] s3 [G3];
  logic [2:0] v;

  always_ff @(posedge clk_i) begin
    v       <= {v[1:0], valid_i};
    valid_o <= v[2];
    for (int g = 0; g < G1; g++) begin
      automatic logic [2:0] n;
      n = '0;
      for (int i = 0; i < 6; i++) if (6*g+i < P) n += 3'(bits_i[(6*g+i) % P]);
      s1[g] <= n;
    end
    for (int g = 0; g < G2; g++) s2[g] <= 4'(s1[2*g]) + ((2*g+1 < G1) ? 4'(s1[(2*g+1) % G1]) : 4'd0);
    for (int g = 0; g < G3; g++) s3[g] <= 5'(s2[2*g]) + ((2*g+1 < G2) ? 5'(s2[(2*g+1) % G2]) : 5'd0);
    begin
      automatic logic [6:0] n;
      n = '0;
      for (int g = 0; g < G3; g++) n += 7'(s3[g]);
      count_o <= n;
    end
  end

endmodule
