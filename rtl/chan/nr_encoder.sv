// Random information bits, 5G NR encoder and the reordering the decoder expects.
// Frames go through two stages at the same time: (1) stream the information in and
// accumulate the row sums, then solve for the parity columns; (2) read the
// codeword out, columns 2 to 26, each aligned to the row that uses it first.
module nr_encoder
  import nr_pkg::*;
  import sched_pkg::*;
(
  input  logic         clk_i,
  input  logic         rst_n_i,
  input  logic         seed_load_i,
  input  logic [31:0]  seed_i,
  input  logic         run_i,          // start new frames
  output logic         start_o,        // a new frame begins
  input  logic         ready_i,        // the decoder has room for a frame
  output logic         valid_o,
  output logic [P-1:0] data_o
);

  localparam int EB = 4;               // codeword buffers

  // Shifts split into words and lanes at compile time, 384/48 is not a power of two
  typedef logic [31:0][2:0] word_t;
  typedef logic [31:0][5:0] lane_t;
  function automatic word_t col_words(int step);     // step 1: of the column that follows
    for (int c = 0; c < 32; c++) begin
      automatic int n;
      n = (c + step > 26) ? 2 : c + step;
      col_words[c] = 3'(int'(COL_SHIFT[n]) / P);
    end
  endfunction
  function automatic lane_t col_lanes();
    for (int c = 0; c < 32; c++) col_lanes[c] = (c < 27) ? 6'(int'(COL_SHIFT[c % 27]) % P) : '0;
  endfunction
  function automatic word_t enc_words(int r);
    for (int c = 0; c < 32; c++) enc_words[c] = (c < 22) ? 3'(int'(ENC[r][c % 22]) / P) : '0;
  endfunction
  function automatic lane_t enc_lanes(int r);
    for (int c = 0; c < 32; c++) enc_lanes[c] = (c < 22) ? 6'(int'(ENC[r][c % 22]) % P) : '0;
  endfunction
  localparam word_t NEXT_W = col_words(1);
  localparam lane_t COL_R  = col_lanes();

  // ---- stage 1: information and row sums ----
  typedef enum logic [2:0] {S_IDLE, S_INFO, S_FLUSH, S_P22, S_GAP, S_REST, S_WAIT} state_e;
  state_e     st;
  logic [4:0] col;
  logic [2:0] w;
  logic [2:0] cnt;
  logic [1:0] wb;
  logic [2:0] used;
  logic       info_en, made, freed, start_ok;
  logic [63:0] info;

  xs128 #(.ID(1000)) u_i0 (.clk_i, .load_i(seed_load_i), .seed_i, .en_i(info_en), .q_o(info[31:0]));
  xs128 #(.ID(1001)) u_i1 (.clk_i, .load_i(seed_load_i), .seed_i, .en_i(info_en), .q_o(info[63:32]));

  assign info_en = st == S_INFO;

  always_ff @(posedge clk_i) begin
    start_o <= 1'b0;
    made    <= 1'b0;
    if (!rst_n_i) begin
      st <= S_IDLE; start_ok <= 1'b0; col <= '0; w <= '0; cnt <= '0; wb <= '0; used <= '0;
    end else begin
      used     <= used + 3'(made) - 3'(freed);
      start_ok <= run_i && used < 3'(EB - 1);
      unique case (st)
        S_IDLE: if (start_ok) begin
          st      <= S_INFO;
          start_o <= 1'b1;
          col     <= '0;
          w       <= '0;
        end
        S_INFO: begin
          w <= w + 1'b1;
          if (w == 3'(W - 1)) begin
            w   <= '0;
            col <= col + 1'b1;
            if (col == 5'd21) begin
              st  <= S_FLUSH;
              cnt <= '0;
            end
          end
        end
        S_FLUSH: begin
          cnt <= cnt + 1'b1;
          if (cnt == 3'd7) st <= S_P22;
        end
        S_P22, S_REST: begin
          w <= w + 1'b1;
          if (w == 3'(W - 1)) begin
            w   <= '0;
            cnt <= '0;
            st  <= (st == S_P22) ? S_GAP : S_WAIT;
            if (st == S_REST) begin
              made <= 1'b1;
              wb   <= wb + 1'b1;
            end
          end
        end
        S_GAP: begin
          cnt <= cnt + 1'b1;
          if (cnt == 3'd3) st <= S_REST;
        end
        S_WAIT: begin                      // until start_ok has seen the new count
          cnt <= cnt + 1'b1;
          if (cnt == 3'd3) st <= S_IDLE;
        end
        default: st <= S_IDLE;
      endcase
    end
  end

  // Codeword memory: 22 information columns, 5 parity columns
  (* ram_style = "block" *) logic [P-1:0] imem [1024];

  logic         iv1;
  logic [4:0]   icol1;
  logic [2:0]   iw1;
  logic [1:0]   wb1;
  logic [P-1:0] id1, id2;
  always_ff @(posedge clk_i) begin
    iv1   <= info_en;
    icol1 <= col;
    iw1   <= w;
    wb1   <= wb;
    id1   <= info[P-1:0];
    id2   <= id1;
    if (iv1) imem[{wb1, icol1, iw1}] <= id1;
  end

  // Row sums: rotate the word, then every lane adds into its own word address
  logic [2:0]   sra;
  logic [P-1:0] sum_q [5];
  for (genvar r = 0; r < 5; r++) begin : g_row
    localparam word_t EW = enc_words(r);
    localparam lane_t ER = enc_lanes(r);
    (* keep = "true" *) logic [4:0] col_r;
    (* keep = "true" *) logic       inf_r;
    logic [2:0]   shw, iw2;
    logic [5:0]   shr;
    logic         c0;
    (* keep = "true" *) logic en;
    logic [5:0]   rot [3];
    logic [2:0]   wd  [4], wn;            // word, and the one after it for wrapped lanes
    logic [3:0]   v, f;
    logic [P-1:0] r2, r1, r0, rx, rx_q, wrap;
    logic         we, clr;

    always_ff @(posedge clk_i) begin
      // rotate right by the shift = rotate left by its complement
      col_r  <= col;
      inf_r  <= info_en;
      shw    <= EW[col_r];
      shr    <= ER[col_r];
      en     <= inf_r && ENC[r][col_r] != 9'd511;
      iw2    <= iw1;
      c0     <= icol1 == 5'd0;
      rot[0] <= shr;
      wd[0]  <= (4'(iw2) + 4'(shw) >= 4'(W)) ? 3'(4'(iw2) + 4'(shw) - 4'(W)) : 3'(iw2 + shw);
      v      <= {v[2:0], en};
      f      <= {f[2:0], c0};
      r2     <= id2;
      for (int i = 1; i < 3; i++) rot[i] <= rot[i-1];
      for (int i = 1; i < 4; i++) wd[i] <= wd[i-1];
      wn  <= (wd[2] == 3'(W - 1)) ? 3'd0 : wd[2] + 1'b1;
      we  <= v[3];
      clr <= f[3];
      for (int j = 0; j < P; j++) begin
        for (int s = 0; s < 4; s++) begin
          if (rot[0][5:4] == 2'(s)) r1[j] <= r2[(j + 2*P - 16 * s) % P];
          if (rot[1][3:2] == 2'(s)) r0[j] <= r1[(j + P - 4 * s) % P];
          if (rot[2][1:0] == 2'(s)) rx[j] <= r0[(j + P - s) % P];
        end
        wrap[j] <= 6'(j) < rot[2];
        rx_q[j] <= rx[j];
      end
    end
    for (genvar j = 0; j < P; j++) begin : g_l
      (* ram_style = "distributed" *) logic acc [8];
      logic [2:0] a;
      logic       old;
      assign old = acc[a];
      always_ff @(posedge clk_i) begin
        a <= v[3] ? (wrap[j] ? wn : wd[3]) : sra;
        if (we) acc[a] <= rx_q[j] ^ (old & ~clr);
        sum_q[r][j] <= old;
      end
    end
  end

  // Parity: p22 = sum of rows 0..3; p23 = s0 + p22 shifted by one; p24, p25 follow
  logic is_p22, is_rest;                 // one clock for the address registers
  logic [2:0] w_q;
  logic [1:0] wb_d;
  assign sra = w;
  logic [3:0]   p22_v, rest_v;
  logic [2:0]   pw [4];
  logic [P-1:0] p22m [8];
  logic [P-1:0] p22_a, p22_b, s0q, s1q, s2q, s4q, p22s, p22x, p23, p24, s1r, s2r, s4r;
  logic [P-1:0] p22y, p23y, p24y, s4y, s2y;
  logic         p22_we;
  logic [1:0]   wb_q [4];
  logic [2:0]   p22_wa;
  logic [P-1:0] p22_d;

  always_ff @(posedge clk_i) begin
    is_p22  <= st == S_P22;
    is_rest <= st == S_REST;
    w_q     <= w;
    wb_d    <= wb;
    p22_v   <= {p22_v[2:0], is_p22};
    rest_v  <= {rest_v[2:0], is_rest};
    pw[0]   <= w_q;
    for (int i = 1; i < 4; i++) pw[i] <= pw[i-1];
    // cycle 1: sum_q valid
    p22_we <= p22_v[0];
    p22_wa <= pw[0];
    p22_d  <= sum_q[0] ^ sum_q[1] ^ sum_q[2] ^ sum_q[3];
    if (p22_we) p22m[p22_wa] <= p22_d;
    // second pass
    p22_a <= p22m[pw[0]];
    p22_b <= p22m[(pw[0] == 3'(W - 1)) ? 3'd0 : pw[0] + 1'b1];
    s0q <= sum_q[0]; s1q <= sum_q[1]; s2q <= sum_q[2]; s4q <= sum_q[4];
    p22x <= p22_a;
    p23  <= s0q ^ {p22_b[0], p22_a[P-1:1]};
    s1r  <= s1q ^ p22_a;
    s2r  <= s2q;
    s4r  <= s4q;
    p22y <= p22x; p23y <= p23; p24y <= s1r ^ p23; s2y <= s2r; s4y <= s4r;
    wb_q[0] <= wb_d;
    for (int i = 1; i < 4; i++) wb_q[i] <= wb_q[i-1];
  end

  // ---- stage 2: read out ----
  logic       run2;
  logic [4:0] c2;
  logic [3:0] n2;
  logic [2:0] w2;
  logic [1:0] rb;
  logic [4:0] avail_dly;
  logic [2:0] full;

  always_ff @(posedge clk_i) begin
    freed     <= 1'b0;
    avail_dly <= {avail_dly[3:0], made};
    if (!rst_n_i) begin
      run2 <= 1'b0; c2 <= 5'd2; n2 <= '0; w2 <= '0; rb <= '0; full <= '0; avail_dly <= '0;
    end else begin
      full <= full + 3'(avail_dly[4]) - 3'(freed);
      if (!run2) begin
        run2 <= full != '0 && ready_i && !freed;
        c2   <= 5'd2;
        n2   <= '0;
        w2   <= 3'(COL_SHIFT[2] / P);
      end else begin
        n2 <= n2 + 1'b1;
        w2 <= (w2 == 3'(W - 1)) ? '0 : w2 + 1'b1;
        if (n2 == 4'(W)) begin
          n2 <= '0;
          c2 <= c2 + 1'b1;
          w2 <= NEXT_W[c2];
          if (c2 == 5'd26) begin
            run2  <= 1'b0;
            freed <= 1'b1;
            rb    <= rb + 1'b1;
          end
        end
      end
    end
  end

  // Parity columns 22 to 26
  logic [P-1:0] pd [5], pq [5];
  assign pd = '{p22y, p23y, p24y, p24y ^ s2y, s4y};
  for (genvar i = 0; i < 5; i++) begin : g_pmem
    (* ram_style = "distributed" *) logic [P-1:0] mem [32];
    (* keep = "true" *) logic [4:0] pra;
    always_ff @(posedge clk_i) begin
      pra <= {rb, w2};
      if (rest_v[3]) mem[{wb_q[3], pw[3]}] <= pd[i];
      pq[i] <= mem[pra];
    end
  end

  logic [9:0]   ira;
  logic [4:0]   psel;
  logic         is_par;
  logic [P-1:0] iq, iq2, pq2, dm;
  logic [3:0]   v2, h2;
  logic [4:0]   cq [4];
  logic [5:0]   rq [4];
  always_ff @(posedge clk_i) begin
    ira   <= {rb, c2, w2};
    v2    <= {v2[2:0], run2};
    h2    <= {h2[2:0], n2 == '0};
    cq[0] <= c2;
    rq[0] <= COL_R[c2];
    for (int i = 1; i < 4; i++) begin
      cq[i] <= cq[i-1];
      rq[i] <= rq[i-1];
    end
    if (v2[0]) iq <= imem[ira];
    iq2 <= iq;
    for (int i = 0; i < 5; i++) psel[i] <= cq[0] == 5'(22 + i);
    pq2 <= '0;
    for (int i = 0; i < 5; i++) if (psel[i]) pq2 <= pq[i];
    is_par <= |psel;
    dm     <= is_par ? pq2 : iq2;
  end

  aligner u_align (
    .clk_i, .valid_i(v2[3]), .head_i(h2[3]), .rot_i(rq[3]), .data_i(dm), .valid_o, .data_o
  );

endmodule
