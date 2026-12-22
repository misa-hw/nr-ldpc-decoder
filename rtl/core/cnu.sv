// Check node for 20 edges. Messages have only four magnitude levels, so instead
// of sorting, each level threshold needs two facts: do all edges reach it, and
// does at most one miss it. Idle edges are fed as positive with full magnitude.
module cnu
  import nr_pkg::*;
(
  input  logic  clk_i,
  input  code_t in_i [20],
  output chk_t  out_o        // CNU_LAT clocks later
);

  logic [3:0] par0, par1;
  logic [3:0] all0 [3], one0 [3], all1 [3], one1 [3];   // inputs come from all over the chip
  logic [1:0] all2 [3], one2 [3];
  logic [1:0] par2;
  logic [2:0] all3, one3;
  logic       par3;

  always_ff @(posedge clk_i) begin
    for (int g = 0; g < 4; g++) begin
      par0[g] <= in_i[5*g].sgn ^ in_i[5*g+1].sgn ^ in_i[5*g+2].sgn ^ in_i[5*g+3].sgn ^ in_i[5*g+4].sgn;
      for (int k = 0; k < 3; k++) begin
        automatic logic [4:0] v;
        for (int e = 0; e < 5; e++) v[e] = in_i[5*g+e].ge[k];
        all0[k][g] <= &v;
        one0[k][g] <= (v == 5'h1f) || (v == 5'h1e) || (v == 5'h1d) || (v == 5'h1b) || (v == 5'h17) || (v == 5'h0f);
      end
    end
    par1 <= par0;
    all1 <= all0;
    one1 <= one0;
    for (int h = 0; h < 2; h++) begin
      par2[h] <= par1[2*h] ^ par1[2*h+1];
      for (int k = 0; k < 3; k++) begin
        all2[k][h] <= all1[k][2*h] & all1[k][2*h+1];
        one2[k][h] <= (all1[k][2*h] & one1[k][2*h+1]) | (one1[k][2*h] & all1[k][2*h+1]);
      end
    end
    par3 <= ^par2;
    for (int k = 0; k < 3; k++) begin
      all3[k] <= &all2[k];
      one3[k] <= (all2[k][0] & one2[k][1]) | (one2[k][0] & all2[k][1]);
    end
    out_o.par  <= par3;
    out_o.min1 <= therm2bin(all3);
    out_o.min2 <= therm2bin(one3);
  end

endmodule
