// 5G NR LDPC decoder, base graph 1, Z = 384, rows 0 to 4 (N = 10368, K = 8448).
// Layered min-sum with 3-bit messages; one iteration of one frame takes 4*W clocks.
module ldpc_decoder
  import nr_pkg::*;
  import sched_pkg::*;
#(
  parameter int CI = 3,
  parameter int CB = 4
) (
  input  logic            clk_i,
  input  logic            rst_n_i,
  input  logic [5:0]      iters_i,
  input  logic            stop_i,         // early stop, iters_i is then the maximum
  output logic            iter_o,         // one pulse per frame and iteration

  // Channel values: P per clock, columns 2 to 26, pre-aligned (see ch_buf)
  input  logic            valid_i,
  output logic            ready_o,        // room for one more frame
  input  logic [P*MB-1:0] data_i,

  // Decoded information bits, natural order, 22*W words per frame
  output logic            valid_o,
  output logic [P-1:0]    data_o
);

  localparam int C_CHK = 5 + CI + CNU_LAT + CB;
  localparam int C_WR  = C_CHK + 6;
  localparam int C_END = C_WR + 4;

  ctl_t ctl_r;             // from the sequencer
  (* keep = "true" *) ctl_t ctl_s [5];   // one clock ahead of cycle 0, four slots each
  ctl_t ctl [C_END+1];
  logic take, ch_frame, rel, done, free;
  logic avail;             // a frame is waiting and there is room for its result

  logic [FRAMES-1:0] stable;

  seq_ctl u_seq (
    .clk_i, .rst_n_i, .iters_i, .stop_i, .stable_i(stable), .avail_i(avail), .take_o(take), .ctl_o(ctl_r), .iter_o
  );

  always_ff @(posedge clk_i) begin
    for (int g = 0; g < 5; g++) ctl_s[g] <= ctl_r;
    ctl[0] <= ctl_s[0];
    for (int i = 1; i <= C_END; i++) ctl[i] <= rst_n_i ? ctl[i-1] : '0;
  end

  // ---- buffer accounting ----
  logic [3:0] n_wait;      // complete frames in the channel buffer, not yet assigned
  logic [3:0] n_ibuf;      // channel buffers in use, including the one being filled
  logic [3:0] n_fly;       // assigned but not yet read out
  logic       row_end;
  logic [2:0] done_buf;

  assign row_end = ctl[C_END].step == 2'd3 && ctl[C_END].word == 3'(W - 1);
  always_ff @(posedge clk_i) begin
    rel  <= ctl[C_END].load && row_end;
    done_buf <= ctl[C_END].obuf;
    done <= ctl[C_END].valid && ctl[C_END].last && row_end;
    if (!rst_n_i) begin
      n_wait <= '0; n_ibuf <= '0; n_fly <= '0; avail <= 1'b0; ready_o <= 1'b0;
      rel <= 1'b0; done <= 1'b0;
    end else begin
      n_wait  <= n_wait + 4'(ch_frame) - 4'(take);
      n_ibuf  <= n_ibuf + 4'(ch_frame) - 4'(rel);
      n_fly   <= n_fly + 4'(take) - 4'(free);
      avail   <= n_wait != '0 && n_fly < 4'(NBUF);
      ready_o <= n_ibuf < 4'(NBUF - 1);
    end
  end

  // ---- slots ----
  function automatic logic [P*4-1:0] flat(code_t c [P]);
    for (int k = 0; k < P; k++) flat[4*k +: 4] = c[k];
  endfunction

  logic                 l_we [20], h_we [20];
  logic [5:0]           l_wa [20];
  logic [P-1:0][LB-1:0] l_wd [20];
  logic [6:0]           h_wa [20];
  logic [P-1:0]         h_wd [20];
  code_t                code [20][P], code4 [20][P];
  code_t                code_q [20][P];
  chk_t                 chk [P], chk4 [P], chk_q [P], chk4_q [P];
  logic [P*MB-1:0]      ch_bus [6];
  logic [19:0]          slot_flip;

  for (genvar s = 0; s < 20; s++) begin : g_slot
    vn_slot #(.S(s), .CI(CI), .CB(CB)) u_slot (
      .clk_i, .ctl_i(ctl_s[s/4]),
      .l_we_i(l_we[SRC[s]]), .l_waddr_i(l_wa[SRC[s]]), .l_wd_i(l_wd[SRC[s]]),
      .l_we_o(l_we[s]), .l_waddr_o(l_wa[s]), .l_wd_o(l_wd[s]),
      .code_o(code[s]), .code4_o(code4[s]),
      .chk_i(chk_q), .chk4_i(chk4_q),
      .ch_i(ch_bus[CH_BUS[s]]),
      .h_we_o(h_we[s]), .h_waddr_o(h_wa[s]), .h_wd_o(h_wd[s]), .flip_o(slot_flip[s])
    );
    logic [P*4-1:0] cq;
    delay #(.WIDTH(P*4), .N(CI)) u_ci (.clk_i, .d_i(flat(code[s])), .q_o(cq));
    always_comb for (int k = 0; k < P; k++) code_q[s][k] = cq[4*k +: 4];
  end

  // ---- check nodes ----
  code_t par [P];
  for (genvar k = 0; k < P; k++) begin : g_chk
    code_t in [20];
    always_comb for (int s = 0; s < 20; s++) in[s] = code_q[s][k];
    cnu u_cnu (.clk_i, .in_i(in), .out_o(chk[k]));

    // Row 4 has three edges, same latency
    logic [11:0] in4;
    code_t a, b, c;
    (* shreg_extract = "no" *) chk_t r;
    delay #(.WIDTH(12), .N(CI)) u_d4 (.clk_i, .d_i({code4[0][k], code4[1][k], par[k]}), .q_o(in4));
    assign {a, b, c} = in4;
    always_ff @(posedge clk_i) begin
      r.par  <= a.sgn ^ b.sgn ^ c.sgn;
      r.min1 <= therm2bin(a.ge & b.ge & c.ge);
      r.min2 <= therm2bin((a.ge & b.ge) | (a.ge & c.ge) | (b.ge & c.ge));
    end
    delay #(.WIDTH(5), .N(CNU_LAT - 1)) u_dr (.clk_i, .d_i(r), .q_o(chk4[k]));

    // Registers, not SRLs: these cover the distance to the slots
    (* shreg_extract = "no" *) logic [9:0] cb [CB-1];
    always_ff @(posedge clk_i) begin
      cb[0] <= {chk[k], chk4[k]};
      for (int i = 1; i < CB - 1; i++) cb[i] <= cb[i-1];
    end
    assign {chk_q[k], chk4_q[k]} = cb[CB-2];
  end

  // ---- decisions unchanged from row step 3 to the next step 2 ----
  // The result is late by a pipeline length, so it leaves out the last step
  localparam int C_FLIP = C_WR + 4;
  logic              flip_q;
  logic [FRAMES-1:0] calm;
  always_ff @(posedge clk_i) begin
    flip_q <= |slot_flip[16:0];              // slots with information columns
    for (int f = 0; f < FRAMES; f++)
      if (ctl[C_FLIP].fr == 3'(f)) begin
        calm[f] <= !flip_q && (calm[f] || (ctl[C_FLIP].step == 2'd3 && ctl[C_FLIP].word == '0));
        if (ctl[C_FLIP].step == 2'd2 && ctl[C_FLIP].word == 3'(W - 1)) stable[f] <= calm[f] && !flip_q;
      end
  end

  // ---- channel values in, hard decisions out ----
  ch_buf u_ch (
    .clk_i, .rst_n_i, .valid_i, .data_i, .frame_o(ch_frame),
    .rctl_i(ctl[C_CHK-2]), .bus_o(ch_bus), .ctl0_i(ctl[0]), .par_o(par)
  );

  hard_out u_out (
    .clk_i, .rst_n_i, .we_i(h_we), .waddr_i(h_wa), .wd_i(h_wd),
    .frame_i(done), .buf_i(done_buf), .free_o(free), .valid_o, .data_o
  );

endmodule
