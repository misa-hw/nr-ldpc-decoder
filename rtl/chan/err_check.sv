// Compares the decoded stream with a regenerated copy of the information bits.
module err_check
  import nr_pkg::*;
(
  input  logic         clk_i,
  input  logic         clear_i,
  input  logic         seed_load_i,
  input  logic [31:0]  seed_i,
  input  logic         valid_i,
  input  logic [P-1:0] data_i,
  output logic         frame_o,        // one pulse per checked frame
  output logic [31:0]  frame_err_o,
  output logic [47:0]  bit_err_o,
  output logic [63:0]  sig_o           // signature of every decoded bit
);

  localparam int KW = 22 * W;

  logic [63:0]  ref_bits;
  logic [P-1:0] diff;
  logic [3:0]   v;
  logic [7:0]   n;
  logic [3:0]   e;
  logic [P-1:0] d_q;
  logic [2:0]   c1 [(P + 5) / 6];
  logic [6:0]   c3;
  logic [4:0]   c2 [(P + 23) / 24];
  logic         any;

  xs128 #(.ID(1000)) u_r0 (.clk_i, .load_i(seed_load_i), .seed_i, .en_i(valid_i), .q_o(ref_bits[31:0]));
  xs128 #(.ID(1001)) u_r1 (.clk_i, .load_i(seed_load_i), .seed_i, .en_i(valid_i), .q_o(ref_bits[63:32]));

  always_ff @(posedge clk_i) begin
    v       <= {v[2:0], valid_i};
    d_q     <= data_i;
    diff    <= data_i ^ ref_bits[P-1:0];
    frame_o <= 1'b0;
    for (int g = 0; g < (P + 5) / 6; g++) begin
      automatic logic [5:0] b;
      for (int i = 0; i < 6; i++) b[i] = (6*g+i < P) ? diff[(6*g+i) % P] : 1'b0;
      c1[g] <= 3'(b[0]) + 3'(b[1]) + 3'(b[2]) + 3'(b[3]) + 3'(b[4]) + 3'(b[5]);
    end
    for (int g = 0; g < (P + 23) / 24; g++) begin
      automatic logic [4:0] s;
      s = '0;
      for (int i = 0; i < 4; i++) if (4*g+i < (P + 5) / 6) s += 5'(c1[(4*g+i) % ((P + 5) / 6)]);
      c2[g] <= s;
    end
    begin
      automatic logic [6:0] s;
      s = '0;
      for (int g = 0; g < (P + 23) / 24; g++) s += 7'(c2[g]);
      c3 <= s;
    end
    if (v[0]) sig_o <= {sig_o[62:0], sig_o[63]} ^ 64'(d_q);
    if (v[3]) begin
      bit_err_o <= bit_err_o + 48'(c3);
      any       <= any | (c3 != '0);
      n         <= n + 1'b1;
      if (n == 8'(KW - 1)) begin
        n       <= '0;
        any     <= 1'b0;
        frame_o <= 1'b1;
        if (any || c3 != '0) frame_err_o <= frame_err_o + 1'b1;
      end
    end
    if (clear_i) begin
      v <= '0; n <= '0; any <= 1'b0; sig_o <= '0; bit_err_o <= '0; frame_err_o <= '0;
    end
  end
endmodule
