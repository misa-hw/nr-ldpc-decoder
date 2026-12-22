// Six lanes of  sat(a - b)  in one DSP48E1. Each lane has an 8-bit field; the
// offsets keep every field positive, so no borrow crosses into its neighbour.
//   a = q + OFS, b = n + OFS, both unsigned, |q - n| < 64
module sub_sat
  import nr_pkg::*;
#(
  parameter int BW = 4
) (
  input  logic              clk_i,
  input  logic [5:0][6:0]   a_i,
  input  logic [5:0][BW-1:0] b_i,
  output logic [5:0][LB-1:0] y_o     // 3 clocks later
);

  logic [47:0] c, ab;
  logic [47:0] c_q, ab_q;
  (* use_dsp = "yes" *) logic [47:0] p_q;

  always_comb
    for (int i = 0; i < 6; i++) begin
      c[8*i +: 8]  = 8'(signed'(a_i[i])) + 8'd64;
      ab[8*i +: 8] = 8'(b_i[i]);
    end

  always_ff @(posedge clk_i) begin
    c_q  <= c;
    ab_q <= ab;
    p_q  <= c_q - ab_q;
    for (int i = 0; i < 6; i++) begin
      automatic logic [6:0] f;
      f = p_q[8*i +: 7];              // result + 64
      if (f[6]) y_o[i] <= (|f[5:4]) ? 5'h0f : {1'b0, f[3:0]};
      else      y_o[i] <= (&f[5:4]) ? {1'b1, f[3:0]} : 5'h10;
    end
  end

endmodule
