// One processing slot: handles one codeword column per time step, P edges per
// clock. Slot 0 (column 0) also serves row 4, which shares its time step with row 1.
module vn_slot
  import nr_pkg::*;
  import sched_pkg::*;
#(
  parameter int S  = 2,
  parameter int CI = 2,       // register stages from the slots to the check nodes
  parameter int CB = 2        // and back
) (
  input  logic                 clk_i,
  input  ctl_t                 ctl_i,       // one clock before cycle 0
  // values written by the slot this one reads from
  input  logic                 l_we_i,
  input  logic [5:0]           l_waddr_i,
  input  logic [P-1:0][LB-1:0] l_wd_i,
  // own results
  output logic                 l_we_o,
  output logic [5:0]           l_waddr_o,
  output logic [P-1:0][LB-1:0] l_wd_o,
  // check nodes
  output code_t                code_o  [P],
  output code_t                code4_o [P],  // row 4, slots 0 and 1
  input  chk_t                 chk_i   [P],
  input  chk_t                 chk4_i  [P],
  // channel values, aligned with the message write
  input  logic [P*MB-1:0]      ch_i,
  // hard decisions, write address one clock ahead of the data
  output logic                 h_we_o,
  output logic [6:0]           h_waddr_o,
  output logic [P-1:0]         h_wd_o,
  output logic                 flip_o       // a lane changed its decision, 3 clocks after h_wd_o
);

  // Cycle numbers of the pipeline stages
  localparam int C_CODE = 5;                       // code register
  localparam int C_CHK  = C_CODE + CI + CNU_LAT + CB;    // local copy of the check result
  localparam int C_NEW  = C_CHK + 2;               // new message
  localparam int C_SUB  = C_NEW + ((S == 0) ? 1 : 0);
  localparam int C_L    = C_SUB + 3;               // new value
  localparam int C_WR   = C_L + ((S == 0) ? 0 : 1);

  // Every slot keeps its own copy of the control word
  (* keep = "true" *) ctl_t ctl0;
  ctl_t ctl [C_WR+1];
  assign ctl[0] = ctl0;
  always_ff @(posedge clk_i) begin
    ctl0 <= ctl_i;
    for (int i = 1; i <= C_WR; i++) ctl[i] <= ctl[i-1];
  end

  // ---- read ----
  logic [P-1:0][LB-1:0] la;
  logic [P-1:0][MB-1:0] nq, nold;
  logic                 nclr;
  logic                 nwe;
  logic [6:0]           nra, nwa;
  logic [P*MB-1:0]      nwd;

  post_mem #(
    .DEEP_M (DEEP[SRC[S]]),
    .DIST_M (DIST[S]),
    .RREG_M (RREG[S]),
    .FIRST_M(FIRST[S])
  ) u_post (
    .clk_i, .ctl_i(ctl0), .rd_o(la),
    .we_i(l_we_i), .waddr_i(l_waddr_i), .wd_i(l_wd_i)
  );

  always_ff @(posedge clk_i) begin
    nra  <= {ctl_i.step, ctl_i.fw};        // one clock early, for the extra register
    nclr <= ctl0.first && !CH_FIRST[S][ctl0.step];
    nold <= nq;
  end

  msg_mem u_msg (
    .clk_i, .raddr_i(nra), .clr_i(nclr), .rd_o(nq),
    .we_i(nwe), .waddr_i(nwa), .wd_i(nwd)
  );

  // ---- subtract the old message, quantise ----
  localparam int NC = (P + 15) / 16;               // control copies, 16 lanes each
  (* keep = "true" *) logic idle_q4 [NC];
  always_ff @(posedge clk_i) begin
    for (int g = 0; g < NC; g++) idle_q4[g] <= !(ctl[3].valid && ACT[S][ctl[3].step]) || (S == 1 && ctl[3].step == 2'd0);
  end

  logic [P-1:0][QB-1:0] q24;           // value - message, offset 24
  logic [P-1:0][QB-1:0] qd;            // delayed to the subtraction, offset 24 or 32
  logic [P-1:0][2:0]    own;           // own sign and level, for the new message

  for (genvar k = 0; k < P; k++) begin : g_q
    code_t cd;
    (* keep = "true" *) logic low;
    assign cd = to_code(q24[k]);
    always_ff @(posedge clk_i) begin
      q24[k] <= bias_sub(la[k], nold[k]);
      low    <= cd.ge[2] | (cd.ge[0] & ~cd.ge[1]);
      if (idle_q4[k/16]) code_o[k] <= '{sgn: 1'b0, ge: '1};
      else         code_o[k] <= cd;
    end
    // Slot 1 is hidden from row 1 while it works for row 4, its own value is not
    if (S == 1) begin : g_own
      assign own[k] = {code4_o[k].sgn, code4_o[k].ge[1], low};
    end else begin : g_own
      assign own[k] = {code_o[k].sgn, code_o[k].ge[1], low};
    end
  end

  // ---- row 4 path ----
  chk_t chk_q [P];
  logic [P-1:0][MB-1:0] nnew;

  if (S == 0) begin : g_r4
    logic [P-1:0][MB-1:0] n4old, n4new;
    logic [P-1:0][QB-1:0] q4;
    (* keep = "true" *) logic [P-1:0][QB-1:0] pre;
    logic [P-1:0][2:0]    own4;
    (* keep = "true" *) logic [P-1:0][5:0] nsum;             // offset 32
    logic [4:0]           ra4, wa4;
    logic                 clr4, we4;
    chk_t                 chk4_q [P];

    always_ff @(posedge clk_i) begin
      ra4  <= ctl0.fw;
      clr4 <= ctl[1].first || ctl[1].step != 2'd0;   // contributes in step 0 only
    end
    msg_mem #(.AW(5), .STYLE("distributed")) u_msg4 (
      .clk_i, .raddr_i(ra4), .clr_i(clr4), .rd_o(n4old),
      .we_i(we4), .waddr_i(wa4), .wd_i(n4new)
    );
    always_ff @(posedge clk_i) begin
      we4 <= ctl[C_NEW-1].valid && ctl[C_NEW-1].step == 2'd0;
      wa4 <= ctl[C_NEW-1].fw;
      chk4_q <= chk4_i;
      for (int k = 0; k < P; k++) begin
        automatic code_t c;
        c = to_code(q4[k]);
        q4[k]      <= bias_sub(la[k], n4old[k]);
        code4_o[k] <= c;
        own4[k]    <= {c.sgn, therm2bin(c.ge)};
      end
    end

    logic [P-1:0][2:0] own4d;
    delay #(.WIDTH(P*3), .N(C_CHK - C_CODE)) u_dc4 (.clk_i, .d_i(own4), .q_o(own4d));
    logic [P-1:0] sg4;
    logic [P-1:0][1:0] lv4;
    logic step0;
    always_ff @(posedge clk_i) begin
      step0 <= ctl[C_CHK].step == 2'd0;
      for (int k = 0; k < P; k++) begin
        sg4[k] <= own4d[k][2] ^ chk4_q[k].par;
        lv4[k] <= (own4d[k][1:0] == chk4_q[k].min1) ? chk4_q[k].min2 : chk4_q[k].min1;
        n4new[k] <= step0 ? neg_msg(sg4[k], lv4[k], ctl[C_CHK+1].phase) : '0;
        nsum[k]  <= 6'({~nnew[k][3], nnew[k][2:0]}) + 6'({~n4new[k][3], n4new[k][2:0]}) + 6'd16;
      end
    end

    // value without either old message, offset 32
    logic [P-1:0][MB-1:0] n4old_q;
    always_ff @(posedge clk_i) begin
      n4old_q <= n4old;
      for (int k = 0; k < P; k++)
        pre[k] <= q24[k] + QB'({~n4old_q[k][MB-1], n4old_q[k][MB-2:0]});
    end
    delay #(.WIDTH(P*QB), .N(C_SUB - C_CODE)) u_dq (.clk_i, .d_i(pre), .q_o(qd));

    for (genvar b = 0; b < (P + 5) / 6; b++) begin : g_sub
      logic [5:0][QB-1:0] a;
      logic [5:0][5:0] n;
      logic [5:0][LB-1:0] y;
      always_comb
        for (int i = 0; i < 6; i++) begin
          a[i] = (6*b+i < P) ? qd[(6*b+i) % P] : '0;
          n[i] = (6*b+i < P) ? nsum[(6*b+i) % P] : '0;
        end
      sub_sat #(.BW(6)) u_sub (.clk_i, .a_i(a), .b_i(n), .y_o(y));
      for (genvar i = 0; i < 6; i++) begin : g_o
        if (6*b+i < P) begin : g_y
          assign l_wd_o[6*b+i] = y[i];
        end
      end
    end
  end else begin : g_std
    logic [P-1:0][LB-1:0] ln;
    delay #(.WIDTH(P*QB), .N(C_SUB - C_CODE + 1)) u_dq (.clk_i, .d_i(q24), .q_o(qd));
    for (genvar b = 0; b < (P + 5) / 6; b++) begin : g_sub
      logic [5:0][QB-1:0] a;
      logic [5:0][4:0] n;                   // message with the same offset 24
      logic [5:0][LB-1:0] y;
      always_comb
        for (int i = 0; i < 6; i++) begin
          a[i] = (6*b+i < P) ? qd[(6*b+i) % P] : '0;
          n[i] = (6*b+i < P) ? {1'b1, ~nnew[(6*b+i) % P][3], nnew[(6*b+i) % P][2:0]} : '0;
        end
      sub_sat #(.BW(5)) u_sub (.clk_i, .a_i(a), .b_i(n), .y_o(y));
      for (genvar i = 0; i < 6; i++) begin : g_o
        if (6*b+i < P) begin : g_y
          assign ln[6*b+i] = y[i];
        end
      end
    end
    always_ff @(posedge clk_i) l_wd_o <= ln;
    if (S == 1) begin : g_c4
      always_ff @(posedge clk_i)
        for (int k = 0; k < P; k++) code4_o[k] <= to_code(q24[k]);
    end else begin : g_n4
      always_comb for (int k = 0; k < P; k++) code4_o[k] = '0;
    end
  end

  // ---- new message ----
  logic [P-1:0][2:0] ownd;
  logic [P-1:0]      sg;
  logic [P-1:0][1:0] lv;
  logic              sel4;
  delay #(.WIDTH(P*3), .N(C_CHK - C_CODE)) u_dc (.clk_i, .d_i(own), .q_o(ownd));

  (* keep = "true" *) logic [1:0] ph_q   [NC];
  (* keep = "true" *) logic       load_q [NC];
  always_ff @(posedge clk_i)
    for (int g = 0; g < NC; g++) begin
      ph_q[g]   <= ctl[C_CHK].phase;
      load_q[g] <= ctl[C_CHK+1].load;
    end

  always_ff @(posedge clk_i) begin
    sel4 <= ctl[C_CHK-2].step == 2'd0;
    for (int k = 0; k < P; k++) chk_q[k] <= (S == 1 && sel4) ? chk4_i[k] : chk_i[k];
    for (int k = 0; k < P; k++) begin
      sg[k]   <= ownd[k][2] ^ chk_q[k].par;
      lv[k]   <= (ownd[k][1:0] == chk_q[k].min1) ? chk_q[k].min2 : chk_q[k].min1;
      nnew[k] <= neg_msg(sg[k], lv[k], ph_q[k/16]);
      nwd[MB*k +: MB] <= load_q[k/16] ? ch_i[MB*k +: MB] : nnew[k];
    end
    // During a frame's last iteration its message memory already takes the next frame
    if (ctl[C_NEW].load) begin
      nwe <= CH_LOAD[S][ctl[C_NEW].step];
      nwa <= {CH_STEP[S][ctl[C_NEW].step], ctl[C_NEW].fw};
    end else begin
      nwe <= ctl[C_NEW].valid && ACT[S][ctl[C_NEW].step];
      nwa <= {ctl[C_NEW].step, ctl[C_NEW].fw};
    end
  end

  // ---- write back ----
  always_ff @(posedge clk_i) begin
    l_we_o    <= ctl[C_WR-1].valid && ACT[S][ctl[C_WR-1].step];
    l_waddr_o <= {WREG[S][ctl[C_WR-1].step], ctl[C_WR-1].fw};
    h_we_o    <= ctl[C_WR-2].valid && ctl[C_WR-2].last && HARD[S][ctl[C_WR-2].step];
    h_waddr_o <= {ctl[C_WR-2].step == 2'd3, ctl[C_WR-2].obuf, ctl[C_WR-2].word};
  end
  always_comb for (int k = 0; k < P; k++) h_wd_o[k] = l_wd_o[k][LB-1];

  // ---- early stop: compare decisions before and after ----
  if (S < 17) begin : g_flip
    logic [P-1:0]         was, now;
    logic [(P+2)/3-1:0]   f1;
    logic [(P+17)/18-1:0] f2;
    (* keep = "true" *) logic we_f;          // copy of l_we_o
    always_comb for (int k = 0; k < P; k++) now[k] = la[k][LB-1];
    delay #(.WIDTH(P), .N(C_WR - 3)) u_was (.clk_i, .d_i(now), .q_o(was));
    always_ff @(posedge clk_i) begin
      we_f <= ctl[C_WR-1].valid && ACT[S][ctl[C_WR-1].step];
      for (int g = 0; g < (P + 2) / 3; g++) begin
        automatic logic o;
        o = 1'b0;
        for (int i = 0; i < 3; i++) if (3*g+i < P) o |= was[(3*g+i) % P] ^ h_wd_o[(3*g+i) % P];
        f1[g] <= o && we_f;
      end
      for (int g = 0; g < (P + 17) / 18; g++) begin
        automatic logic o;
        o = 1'b0;
        for (int i = 0; i < 6; i++) if (6*g+i < (P + 2) / 3) o |= f1[(6*g+i) % ((P + 2) / 3)];
        f2[g] <= o;
      end
      flip_o <= |f2;
    end
  end else begin : g_no_flip
    assign flip_o = 1'b0;
  end

endmodule
