// Adds quantised Gaussian noise to P code bits per clock. Each lane draws directly
// from the 16-level distribution of the channel value (alias method), so there is
// no Gaussian generator and no rounding error beyond 2^-20 in probability.
module noise_gen
  import nr_pkg::*;
(
  input  logic            clk_i,
  // table: entry = {threshold[15:0], alias[3:0]}, distribution for a 0 bit
  input  logic            tbl_clk_i,       // free-running copy of clk_i
  input  logic            tbl_we_i,
  input  logic [3:0]      tbl_addr_i,
  input  logic [19:0]     tbl_data_i,

  input  logic            seed_load_i,
  input  logic [31:0]     seed_i,

  input  logic            valid_i,
  input  logic [P-1:0]    bits_i,
  output logic            valid_o,         // 5 clocks later
  output logic [P*MB-1:0] val_o,
  output logic [P-1:0]    flip_o           // hard-decision channel errors
);

  localparam int NG = (P * 20 + 31) / 32;

  logic [NG*32-1:0] rnd, rnd_q;
  logic [P-1:0]     b0, b1, b2, b3;
  logic [3:0]       v;

  for (genvar g = 0; g < NG; g++) begin : g_rng
    (* keep = "true" *) logic en_q;
    always_ff @(posedge clk_i) en_q <= valid_i;
    xs128 #(.ID(g)) u_rng (.clk_i, .load_i(seed_load_i), .seed_i, .en_i(en_q), .q_o(rnd[32*g +: 32]));
  end

  // Table writes, one copy for every 8 lanes
  localparam int NT = (P + 7) / 8;
  (* keep = "true" *) logic        twe [NT];
  (* keep = "true" *) logic [3:0]  ta  [NT];
  (* keep = "true" *) logic [19:0] td  [NT];

  always_ff @(posedge tbl_clk_i)
    for (int g = 0; g < NT; g++) begin
      twe[g] <= tbl_we_i;
      ta[g]  <= tbl_addr_i;
      td[g]  <= tbl_data_i;
    end

  always_ff @(posedge clk_i) begin
    rnd_q   <= rnd;
    b0      <= bits_i;
    b1      <= b0;
    b2      <= b1;
    b3      <= b2;
    v       <= {v[2:0], valid_i};
    valid_o <= v[3];
  end

  for (genvar k = 0; k < P; k++) begin : g_lane
    (* ram_style = "distributed" *) logic [9:0] tblh [16], tbll [16];
    logic [19:0] e;
    (* keep = "true" *) logic [3:0] a, b;   // two copies of the table address
    logic [3:0]  i2, i3, a3;
    logic [15:0] u2;
    logic        lt;
    logic [3:0]  s;
    assign s = lt ? i3 : a3;
    always_ff @(posedge tbl_clk_i)
      if (twe[k/8]) begin
        tblh[ta[k/8]] <= td[k/8][19:10];
        tbll[ta[k/8]] <= td[k/8][9:0];
      end
    always_ff @(posedge clk_i) begin
      a  <= rnd[20*k +: 4];
      b  <= rnd[20*k +: 4];
      e[19:10] <= tblh[b];
      e[9:0]   <= tbll[a];
      i2 <= a;
      u2 <= rnd_q[20*k + 4 +: 16];
      lt <= u2 < e[19:4];
      i3 <= i2;
      a3 <= e[3:0];
      // level s stands for value s - 8; a 1 bit mirrors the distribution
      val_o[MB*k +: MB] <= {~s[3], s[2:0]} ^ {4{b3[k]}};
      flip_o[k]         <= ~s[3];
    end
  end

endmodule
