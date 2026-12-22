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
  logic [P-1:0] diff, d_q;
  logic         v, cv, nz_v, nz, last, any, bad;
  logic [6:0]   n_err;
  logic [7:0]   n;
  logic [3:0]   unused;

  // Xorshift step with period 2^64 - 1: two wrong bits can not cancel each other
  // the way they can in a plain rotate and XOR
  function automatic logic [63:0] step(logic [63:0] s);
    logic [63:0] t;
    t = s ^ (s << 7);
    return t ^ (t >> 9);
  endfunction

  xs128 #(.ID(1000)) u_r0 (.clk_i, .load_i(seed_load_i), .seed_i, .en_i(valid_i), .q_o(ref_bits[31:0]));
  xs128 #(.ID(1001)) u_r1 (.clk_i, .load_i(seed_load_i), .seed_i, .en_i(valid_i), .q_o(ref_bits[63:32]));

  popcount u_pop (.clk_i, .valid_i(v), .bits_i(diff), .valid_o(cv), .count_o(n_err));

  always_ff @(posedge clk_i) begin
    v    <= valid_i;
    d_q  <= data_i;
    diff <= data_i ^ ref_bits[P-1:0];
    if (v) sig_o <= step(sig_o) ^ 64'(d_q);

    nz_v <= cv;
    nz   <= n_err != '0;
    last <= n == 8'(KW - 1);
    if (cv) n <= (n == 8'(KW - 1)) ? '0 : n + 1'b1;

    frame_o <= nz_v && last;
    bad     <= any | nz;
    if (nz_v) any <= last ? 1'b0 : any | nz;
    if (clear_i) begin
      v <= '0; nz_v <= 1'b0; n <= '0; any <= 1'b0; frame_o <= 1'b0; sig_o <= '0;
    end
  end

  split_cnt #(.IW(7))     u_be (.clk_i, .clear_i, .en_i(cv), .inc_i(n_err), .q_o(bit_err_o));
  split_cnt #(.WIDTH(36)) u_fe (.clk_i, .clear_i, .en_i(frame_o && bad), .inc_i(1'b1), .q_o({unused, frame_err_o}));

endmodule
