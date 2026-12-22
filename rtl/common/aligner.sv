// Reads W+1 consecutive words of a cyclic vector and returns W words that start
// `shift` positions later. The caller handles the word part of the shift.
module aligner
  import nr_pkg::*;
(
  input  logic         clk_i,
  input  logic         valid_i,
  input  logic         head_i,          // first of the W+1 words, gives no output
  input  logic [5:0]   rot_i,           // shift modulo P
  input  logic [P-1:0] data_i,
  output logic         valid_o,         // 5 clocks later
  output logic [P-1:0] data_o
);

  logic [P-1:0] r2, r1, r0, r0d, prev, keep_q;
  (* shreg_extract = "no" *) logic [3:0] v, h;
  logic [5:0]   rot [3];

  always_ff @(posedge clk_i) begin
    v      <= {v[2:0], valid_i};
    h      <= {h[2:0], head_i};
    rot[0] <= rot_i;
    rot[1] <= rot[0];
    rot[2] <= rot[1];
    for (int j = 0; j < P; j++) begin
      for (int s = 0; s < 4; s++) begin
        if (rot_i[5:4]  == 2'(s)) r2[j] <= data_i[(j + 16 * s) % P];
        if (rot[0][3:2] == 2'(s)) r1[j] <= r2[(j + 4 * s) % P];
        if (rot[1][1:0] == 2'(s)) r0[j] <= r1[(j + s) % P];
      end
      keep_q[j] <= (j + int'(rot[2])) < P;
      data_o[j] <= keep_q[j] ? prev[j] : r0d[j];
    end
    r0d <= r0;
    if (v[3]) prev <= r0d;
    valid_o <= v[3] && !h[3];
  end

endmodule
