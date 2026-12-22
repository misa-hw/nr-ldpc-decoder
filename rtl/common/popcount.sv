// Number of ones in a P-bit word, 3 clocks later.
module popcount
  import nr_pkg::*;
(
  input  logic         clk_i,
  input  logic         valid_i,
  input  logic [P-1:0] bits_i,
  output logic         valid_o,
  output logic [6:0]   count_o
);

  localparam int G1 = (P + 5) / 6, G2 = (P + 23) / 24;

  logic [2:0] s1 [G1];
  logic [4:0] s2 [G2];
  logic [1:0] v;

  always_ff @(posedge clk_i) begin
    v       <= {v[0], valid_i};
    valid_o <= v[1];
    for (int g = 0; g < G1; g++) begin
      automatic logic [2:0] n;
      n = '0;
      for (int i = 0; i < 6; i++) if (6*g+i < P) n += 3'(bits_i[(6*g+i) % P]);
      s1[g] <= n;
    end
    for (int g = 0; g < G2; g++) begin
      automatic logic [4:0] n;
      n = '0;
      for (int i = 0; i < 4; i++) if (4*g+i < G1) n += 5'(s1[(4*g+i) % G1]);
      s2[g] <= n;
    end
    begin
      automatic logic [6:0] n;
      n = '0;
      for (int g = 0; g < G2; g++) n += 7'(s2[g]);
      count_o <= n;
    end
  end

endmodule
