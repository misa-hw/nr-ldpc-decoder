// Self-contained test bench on the chip: source, channel, decoder, checker and
// counters, controlled by registers. The data path runs on a gated copy of the
// clock, so an idle or paused chip stays cool.
module bench_core
  import nr_pkg::*;
#(
  parameter int RAMP = 12,                 // clock ramp, see clk_ramp
  parameter int NEAR = 512                 // slow down this many frames before the end
) (
  input  logic        clk_i,
  input  logic        clk_dp_i,        // same clock behind a BUFGCE
  (* keep = "true" *) output logic dp_ce_o,
  input  logic        rst_n_i,
  input  logic        wr_i,
  input  logic        rd_i,
  input  logic [7:0]  addr_i,
  input  logic [31:0] wdata_i,
  input  logic        gate_i,          // toggles every 100 ms
  input  logic        hot_i,           // slow down, then freeze the data path
  output logic [31:0] rdata_o,         // 4 clocks after rd_i
  output logic        busy_o
);

  localparam logic [31:0] ID = 32'h4E52_4C44;   // "NRLD"
`ifdef BUILD_ID
  localparam logic [31:0] BUILD = 32'h`BUILD_ID;   // git commit, top bit: files were changed
`else
  localparam logic [31:0] BUILD = '0;
`endif

  logic        wr;
  logic [7:0]  wa, a_q;
  logic [31:0] wd;
  logic [5:0]  iters;
  logic [31:0] seed, target;
  logic        early, iter_p;
  logic        start, stop, run, active, paused, hold;
  logic [7:0]  boot;
  logic [7:0]  quiet;
  logic        on, slow, low, near, halt, ce;
  logic [31:0] near_at, tgt_sub;
  logic        tgt_big, hi_gt, hi_eq, lo_ge;
  logic        rst_q_n, we_it, we_seed, we_target, boot_end;
  logic        seed_load, core_rst_n, go;
  logic        src_start, src_q, all_done, all_sent, drained, limited;
  logic [7:0]  ne_sent, ne_done;
  logic [31:0] n_src, n_done, fe;
  logic [11:0] n_unused;
  logic [47:0] cycles, waits, raw_err, be, n_iter;
  logic [63:0] sig;

  // ---- registers ----
  always_ff @(posedge clk_i) begin
    wr    <= wr_i;
    wa    <= addr_i;
    wd    <= wdata_i;
    start <= wr && wa == 8'h02 && wd[0];
    stop  <= wr && wa == 8'h02 && wd[1];
    rst_q_n <= rst_n_i;
    if (!rst_q_n) begin
      wr     <= 1'b0;
      iters  <= 6'd10;
      early  <= 1'b0;
      seed   <= 32'd1;
      target <= '0;
    end else begin                       // wd keeps its value after the write
      if (we_it)     {early, iters} <= {wd[8], wd[5:1], wd[0] || wd[5:1] == '0};   // 1 to 63
      if (we_seed)   seed   <= wd;
      if (we_target) target <= wd;
    end
    we_it     <= wr && wa == 8'h03;
    we_seed   <= wr && wa == 8'h04;
    we_target <= wr && wa == 8'h05;
  end

  // ---- run control ----
  // start: hold the data path in reset, load the seeds, then go. The clock may run
  // at 1/8 of its rate here, so the waits are long.
  assign drained = all_done && !src_start && !src_q;
  always_ff @(posedge clk_i) begin
    hold     <= hot_i;
    for (int i = 0; i < 8; i++) begin           // equality in two steps
      ne_sent[i] <= n_src[4*i +: 4] != target[4*i +: 4];
      ne_done[i] <= n_src[4*i +: 4] != n_done[4*i +: 4];
    end
    limited  <= target != '0;
    all_sent <= limited && ne_sent == '0 && !seed_load;
    all_done <= ne_done == '0;
    src_q    <= src_start;
    go       <= run && !all_sent;
    busy_o   <= active || boot != '0;
    tgt_big  <= target[31:$clog2(NEAR)] != '0;  // NEAR is a power of two
    tgt_sub  <= target - 32'(NEAR);
    near_at  <= tgt_big ? tgt_sub : '0;
    hi_gt    <= n_src[31:16] >  near_at[31:16];
    hi_eq    <= n_src[31:16] == near_at[31:16];
    lo_ge    <= n_src[15:0]  >= near_at[15:0];
    near     <= limited && (hi_gt || (hi_eq && lo_ge));
    on       <= boot != '0 || (active && !paused);
    slow     <= hold || near || halt;
    dp_ce_o  <= ce;
    if (!rst_n_i) begin
      boot <= '0; run <= 1'b0; active <= 1'b0; core_rst_n <= 1'b0; seed_load <= 1'b0;
      quiet <= '0; paused <= 1'b0; go <= 1'b0; halt <= 1'b0;
    end else begin
      seed_load <= boot != '0 && !boot[7];
      quiet     <= (drained && !go && active) ? quiet + 8'(quiet != '1) : '0;
      paused    <= hold && run && !halt && (low || paused);
      boot_end  <= boot == 8'd254;
      if (start) begin
        boot       <= 8'd1;
        halt       <= 1'b0;
        core_rst_n <= 1'b0;
        run        <= 1'b0;
        active     <= 1'b0;
      end else if (boot != '0) begin
        boot <= boot + 1'b1;
        if (boot_end) begin
          core_rst_n <= 1'b1;
          run        <= 1'b1;
          active     <= 1'b1;
        end
      end else begin
        if (stop) halt <= 1'b1;
        if ((halt && low) || all_sent) run <= 1'b0;
        if (!run && quiet == '1) active <= 1'b0;
      end
    end
  end

  clk_ramp #(.STEP(RAMP)) u_ramp (.clk_i, .rst_n_i, .on_i(on), .slow_i(slow), .low_o(low), .ce_o(ce));

  split_cnt u_cyc  (.clk_i, .clear_i(seed_load), .en_i(active && !paused), .inc_i(1'b1), .q_o(cycles));
  split_cnt u_wait (.clk_i, .clear_i(seed_load), .en_i(active && paused),  .inc_i(1'b1), .q_o(waits));

  // ---- data path, gated clock ----
  logic            enc_v, dec_rdy, ch_v, out_v, fr, dp_rst_n;
  logic [P-1:0]    enc_d, flip, out_d;
  logic [P*MB-1:0] ch_d;

  logic            seed_l;
  logic [31:0]     seed_q;
  always_ff @(posedge clk_dp_i) begin
    dp_rst_n <= core_rst_n;
    seed_l   <= seed_load;
    seed_q   <= seed;
  end

  nr_encoder u_enc (
    .clk_i(clk_dp_i), .rst_n_i(dp_rst_n), .seed_load_i(seed_l), .seed_i(seed_q), .run_i(go),
    .start_o(src_start), .ready_i(dec_rdy), .valid_o(enc_v), .data_o(enc_d)
  );

  noise_gen u_noise (
    .clk_i(clk_dp_i), .tbl_clk_i(clk_i),
    .tbl_we_i(wr && wa[7:4] == 4'h4), .tbl_addr_i(wa[3:0]), .tbl_data_i(wd[19:0]),
    .seed_load_i(seed_l), .seed_i(seed_q),
    .valid_i(enc_v && dp_rst_n), .bits_i(enc_d), .valid_o(ch_v), .val_o(ch_d), .flip_o(flip)
  );

  ldpc_decoder u_dec (
    .clk_i(clk_dp_i), .rst_n_i(dp_rst_n), .iters_i(iters), .stop_i(early), .iter_o(iter_p),
    .valid_i(ch_v && dp_rst_n), .ready_o(dec_rdy), .data_i(ch_d), .valid_o(out_v), .data_o(out_d)
  );

  err_check u_chk (
    .clk_i(clk_dp_i), .clear_i(seed_l), .seed_load_i(seed_l), .seed_i(seed_q),
    .valid_i(out_v && dp_rst_n), .data_i(out_d),
    .frame_o(fr), .frame_err_o(fe), .bit_err_o(be), .sig_o(sig)
  );

  logic [6:0] raw_n;
  logic       raw_v;
  popcount u_pop (.clk_i(clk_dp_i), .valid_i(ch_v && dp_rst_n), .bits_i(flip), .valid_o(raw_v), .count_o(raw_n));

  split_cnt #(.WIDTH(36)) u_src  (.clk_i(clk_dp_i), .clear_i(seed_l), .en_i(src_start), .inc_i(1'b1), .q_o({n_unused[3:0], n_src}));
  split_cnt #(.WIDTH(36)) u_done (.clk_i(clk_dp_i), .clear_i(seed_l), .en_i(fr), .inc_i(1'b1), .q_o({n_unused[7:4], n_done}));
  split_cnt u_iter (.clk_i(clk_dp_i), .clear_i(seed_l), .en_i(iter_p), .inc_i(1'b1), .q_o(n_iter));
  split_cnt #(.IW(7)) u_raw (.clk_i(clk_dp_i), .clear_i(seed_l), .en_i(raw_v), .inc_i(raw_n), .q_o(raw_err));

  // ---- clock measurement ----
  logic        gate_q, gate_e, gate_clr;
  logic [31:0] clk_cnt, clk_per_gate;
  split_cnt #(.WIDTH(36)) u_clk (.clk_i, .clear_i(gate_clr), .en_i(1'b1), .inc_i(1'b1), .q_o({n_unused[11:8], clk_cnt}));
  always_ff @(posedge clk_i) begin
    gate_q <= gate_i;
    gate_e <= gate_q != gate_i;
    gate_clr <= gate_e || !rst_q_n;
    if (gate_e) clk_per_gate <= clk_cnt + 32'd6;        // clear and output lag
  end

  // ---- read back, all counters sampled in the same clock ----
  logic        snap, snap_q, sel_hi;
  logic [31:0] rd_lo, rd_hi;
  logic [47:0] snap_cyc, snap_it, snap_wait, snap_raw, snap_be;
  logic [31:0] snap_fr, snap_fe;
  logic [63:0] snap_sig;
  always_ff @(posedge clk_i) begin
    snap_q <= wr && wa == 8'h06;
    snap   <= snap_q;
    if (snap) begin
      snap_fr <= n_done; snap_fe <= fe; snap_be <= be; snap_raw <= raw_err;
      snap_cyc <= cycles; snap_wait <= waits; snap_it <= n_iter; snap_sig <= sig;
    end
    if (rd_i) a_q <= addr_i;
    sel_hi  <= a_q[4];
    rdata_o <= sel_hi ? rd_hi : rd_lo;
    unique case (a_q[2:0])
      3'h0:    rd_lo <= ID;
      3'h1:    rd_lo <= {8'd2, 8'(LB), 8'(FRAMES), 8'(P)};
      3'h2:    rd_lo <= {30'd0, paused, busy_o};
      3'h3:    rd_lo <= {23'd0, early, 2'd0, iters};
      3'h4:    rd_lo <= seed;
      3'h5:    rd_lo <= target;
      3'h7:    rd_lo <= BUILD;
      default: rd_lo <= '0;
    endcase
    unique case (a_q[3:0])
      4'h0:    rd_hi  <= snap_fr;
      4'h1:    rd_hi  <= snap_fe;
      4'h2:    rd_hi  <= snap_be[31:0];
      4'h3:    rd_hi  <= 32'(snap_be[47:32]);
      4'h4:    rd_hi  <= snap_raw[31:0];
      4'h5:    rd_hi  <= 32'(snap_raw[47:32]);
      4'h6:    rd_hi  <= snap_cyc[31:0];
      4'h7:    rd_hi  <= 32'(snap_cyc[47:32]);
      4'h8:    rd_hi  <= snap_sig[31:0];
      4'h9:    rd_hi  <= snap_sig[63:32];
      4'ha:    rd_hi  <= clk_per_gate;
      4'hb:    rd_hi  <= snap_wait[31:0];
      4'hc:    rd_hi  <= 32'(snap_wait[47:32]);
      4'hd:    rd_hi  <= snap_it[31:0];
      4'he:    rd_hi  <= 32'(snap_it[47:32]);
      default: rd_hi  <= '0;
    endcase
  end

endmodule
