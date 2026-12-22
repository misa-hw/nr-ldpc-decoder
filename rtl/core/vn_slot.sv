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
  input  ctl_t                 ctl_i,       // cycle 0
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
  // hard decisions
  output logic                 h_we_o,
  output logic [6:0]           h_waddr_o,
  output logic [P-1:0]         h_wd_o
);

  function automatic logic [P*4-1:0] pack(code_t c [P]);
    for (int k = 0; k < P; k++) pack[4*k +: 4] = c[k];
  endfunction

  // Cycle numbers of the pipeline stages
  localparam int C_CODE = 5;                       // code register
  localparam int C_CHK  = C_CODE + CI + 4 + CB;    // local copy of the check result
  localparam int C_NEW  = C_CHK + 2;               // new message
  localparam int C_SUB  = C_NEW + ((S == 0) ? 1 : 0);
  localparam int C_L    = C_SUB + 3;               // new value
  localparam int C_WR   = C_L + ((S == 0) ? 0 : 1);

  ctl_t ctl [C_WR+1];
  assign ctl[0] = ctl_i;
  always_ff @(posedge clk_i)
    for (int i = 1; i <= C_WR; i++) ctl[i] <= ctl[i-1];

  // ---- read ----
  logic [P-1:0][LB-1:0] la;
  logic [P-1:0][MB-1:0] nold;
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
    .clk_i, .ctl_i, .rd_o(la),
    .we_i(l_we_i), .waddr_i(l_waddr_i), .wd_i(l_wd_i)
  );

  always_ff @(posedge clk_i) begin
    nra  <= {ctl_i.step, ctl_i.fw};
    nclr <= ctl[1].first && !CH_FIRST[S][ctl[1].step];
  end

  msg_mem u_msg (
    .clk_i, .raddr_i(nra), .clr_i(nclr), .rd_o(nold),
    .we_i(nwe), .waddr_i(nwa), .wd_i(nwd)
  );

  // ---- subtract the old message, quantise ----
  (* keep = "true" *) logic idle_q4;
  always_ff @(posedge clk_i) begin
    idle_q4 <= !(ctl[3].valid && ACT[S][ctl[3].step]) || (S == 1 && ctl[3].step == 2'd0);
  end

  logic [P-1:0][LB:0]  q8;             // value - message + 8
  code_t               code [P];
  logic [P-1:0][6:0]   qd;             // delayed to the subtraction

  for (genvar k = 0; k < P; k++) begin : g_q
    code_t cd;
    always_ff @(posedge clk_i) q8[k] <= {la[k][LB-1], la[k]} + (LB+1)'({~nold[k][MB-1], nold[k][MB-2:0]});
    assign cd = to_code(q8[k]);
    always_ff @(posedge clk_i) begin
      code[k] <= cd;
      if (idle_q4) code_o[k] <= '{sgn: 1'b0, ge: '1};
      else         code_o[k] <= cd;
    end
  end

  // ---- row 4 path ----
  chk_t chk_q [P];
  logic [P-1:0][MB-1:0] nnew;

  if (S == 0) begin : g_r4
    logic [P-1:0][MB-1:0] n4old, n4new;
    logic [P-1:0][LB:0]   q48;
    logic [P-1:0][6:0]    pre;
    logic [P-1:0][MB:0]   nsum;
    logic [4:0]           ra4, wa4;
    logic                 clr4, we4;
    chk_t                 chk4_q [P];

    always_ff @(posedge clk_i) begin
      ra4  <= ctl_i.fw;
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
        q48[k] <= {la[k][LB-1], la[k]} + (LB+1)'({~n4old[k][MB-1], n4old[k][MB-2:0]});
        code4_o[k] <= to_code(q48[k]);
      end
    end

    logic [P*4-1:0] c4flat;
    delay #(.WIDTH(P*4), .N(C_CHK - C_CODE)) u_dc4 (.clk_i, .d_i(pack(code4_o)), .q_o(c4flat));
    logic [P-1:0] sg4;
    logic [P-1:0][1:0] lv4;
    logic step0;
    always_ff @(posedge clk_i) begin
      step0 <= ctl[C_CHK].step == 2'd0;
      for (int k = 0; k < P; k++) begin
        automatic code_t o;
        o = c4flat[4*k +: 4];
        sg4[k] <= o.sgn ^ chk4_q[k].par;
        lv4[k] <= (therm2bin(o.ge) == chk4_q[k].min1) ? chk4_q[k].min2 : chk4_q[k].min1;
        n4new[k] <= step0 ? neg_msg(sg4[k], lv4[k], ctl[C_CHK+1].phase) : '0;
        nsum[k]  <= 5'({~nnew[k][3], nnew[k][2:0]}) + 5'({~n4new[k][3], n4new[k][2:0]});
      end
    end

    // value + old messages, offset 16
    logic [P-1:0][MB-1:0] n4old_q;
    always_ff @(posedge clk_i) begin
      n4old_q <= n4old;
      for (int k = 0; k < P; k++)
        pre[k] <= 7'(signed'(q8[k])) + 7'({~n4old_q[k][MB-1], n4old_q[k][MB-2:0]});
    end
    delay #(.WIDTH(P*7), .N(C_SUB - C_CODE)) u_dq (.clk_i, .d_i(pre), .q_o(qd));

    for (genvar b = 0; b < (P + 5) / 6; b++) begin : g_sub
      logic [5:0][6:0] a;
      logic [5:0][4:0] n;
      logic [5:0][LB-1:0] y;
      always_comb
        for (int i = 0; i < 6; i++) begin
          a[i] = (6*b+i < P) ? qd[(6*b+i) % P] : '0;
          n[i] = (6*b+i < P) ? nsum[(6*b+i) % P] : '0;
        end
      sub_sat #(.BW(5)) u_sub (.clk_i, .a_i(a), .b_i(n), .y_o(y));
      for (genvar i = 0; i < 6; i++) begin : g_o
        if (6*b+i < P) begin : g_y
          assign l_wd_o[6*b+i] = y[i];
        end
      end
    end
  end else begin : g_std
    logic [P-1:0][LB-1:0] ln;
    logic [P-1:0][5:0]    qs;
    delay #(.WIDTH(P*6), .N(C_SUB - C_CODE + 1)) u_dq (.clk_i, .d_i(q8), .q_o(qs));
    always_comb for (int k = 0; k < P; k++) qd[k] = 7'(signed'(qs[k]));
    for (genvar b = 0; b < (P + 5) / 6; b++) begin : g_sub
      logic [5:0][6:0] a;
      logic [5:0][3:0] n;
      logic [5:0][LB-1:0] y;
      always_comb
        for (int i = 0; i < 6; i++) begin
          a[i] = (6*b+i < P) ? qd[(6*b+i) % P] : '0;
          n[i] = (6*b+i < P) ? {~nnew[(6*b+i) % P][3], nnew[(6*b+i) % P][2:0]} : '0;
        end
      sub_sat #(.BW(4)) u_sub (.clk_i, .a_i(a), .b_i(n), .y_o(y));
      for (genvar i = 0; i < 6; i++) begin : g_o
        if (6*b+i < P) begin : g_y
          assign ln[6*b+i] = y[i];
        end
      end
    end
    always_ff @(posedge clk_i) l_wd_o <= ln;
    if (S == 1) begin : g_c4
      always_ff @(posedge clk_i)
        for (int k = 0; k < P; k++) code4_o[k] <= to_code(q8[k]);
    end else begin : g_n4
      always_comb for (int k = 0; k < P; k++) code4_o[k] = '0;
    end
  end

  // ---- new message ----
  logic [P*4-1:0]    cflat;
  logic [P-1:0]      sg;
  logic [P-1:0][1:0] lv;
  logic              sel4;
  delay #(.WIDTH(P*4), .N(C_CHK - C_CODE)) u_dc (.clk_i, .d_i(pack(code)), .q_o(cflat));

  always_ff @(posedge clk_i) begin
    sel4 <= ctl[C_CHK-2].step == 2'd0;
    for (int k = 0; k < P; k++) chk_q[k] <= (S == 1 && sel4) ? chk4_i[k] : chk_i[k];
    for (int k = 0; k < P; k++) begin
      automatic code_t o;
      o = cflat[4*k +: 4];
      sg[k]   <= o.sgn ^ chk_q[k].par;
      lv[k]   <= (therm2bin(o.ge) == chk_q[k].min1) ? chk_q[k].min2 : chk_q[k].min1;
      nnew[k] <= neg_msg(sg[k], lv[k], ctl[C_CHK+1].phase);
      nwd[MB*k +: MB] <= ctl[C_CHK+1].load ? ch_i[MB*k +: MB] : neg_msg(sg[k], lv[k], ctl[C_CHK+1].phase);
    end
    // During a frame's last iteration its message memory already takes the next frame
    if (ctl[C_CHK+1].load) begin
      nwe <= CH_LOAD[S][ctl[C_CHK+1].step];
      nwa <= {CH_STEP[S][ctl[C_CHK+1].step], ctl[C_CHK+1].fw};
    end else begin
      nwe <= ctl[C_CHK+1].valid && ACT[S][ctl[C_CHK+1].step];
      nwa <= {ctl[C_CHK+1].step, ctl[C_CHK+1].fw};
    end
  end

  // ---- write back ----
  always_ff @(posedge clk_i) begin
    l_we_o    <= ctl[C_WR-1].valid && ACT[S][ctl[C_WR-1].step];
    l_waddr_o <= {WREG[S][ctl[C_WR-1].step], ctl[C_WR-1].fw};
    h_we_o    <= ctl[C_WR-1].valid && ctl[C_WR-1].last && HARD[S][ctl[C_WR-1].step];
    h_waddr_o <= {ctl[C_WR-1].step == 2'd3, ctl[C_WR-1].obuf, ctl[C_WR-1].word};
  end
  always_comb for (int k = 0; k < P; k++) h_wd_o[k] = l_wd_o[k][LB-1];

endmodule
