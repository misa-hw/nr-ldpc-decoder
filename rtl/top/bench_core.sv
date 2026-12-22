// Self-contained test bench on the chip: source, channel, decoder, checker and
// counters, controlled by registers in the core clock domain.
module bench_core
  import nr_pkg::*;
(
  input  logic        clk_i,
  input  logic        rst_n_i,
  input  logic        wr_i,
  input  logic        rd_i,
  input  logic [7:0]  addr_i,
  input  logic [31:0] wdata_i,
  input  logic        gate_i,          // toggles every 100 ms
  output logic [31:0] rdata_o,         // 2 clocks after rd_i
  output logic        busy_o
);

  localparam logic [31:0] ID = 32'h4E52_4C44;   // "NRLD"

  logic [5:0]  iters;
  logic [31:0] seed, target;
  logic        start, stop, run, active, all_done, all_sent, src_q;
  logic [4:0]  boot;
  logic        seed_load, core_rst_n;
  logic [31:0] n_src, n_done;
  logic [47:0] cycles, raw_err;
  logic [47:0] snap_cyc, snap_raw, snap_be;
  logic [31:0] snap_fr, snap_fe;
  logic [63:0] snap_sig;

  // ---- run control ----
  always_ff @(posedge clk_i) begin
    start <= wr_i && addr_i == 8'h02 && wdata_i[0];
    stop  <= wr_i && addr_i == 8'h02 && wdata_i[1];
    if (!rst_n_i) begin
      iters  <= 6'd10;
      seed   <= 32'd1;
      target <= '0;
    end else if (wr_i) begin
      case (addr_i)
        8'h03: iters  <= wdata_i[5:0];
        8'h04: seed   <= wdata_i;
        8'h05: target <= wdata_i;
        default: ;
      endcase
    end
  end

  // start: hold the datapath in reset, load the seeds, then go
  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      boot <= '0; run <= 1'b0; active <= 1'b0; core_rst_n <= 1'b0; seed_load <= 1'b0;
    end else begin
      seed_load <= boot != '0 && !boot[4];
      if (start) begin
        boot       <= 5'd1;
        core_rst_n <= 1'b0;
        run        <= 1'b0;
        active     <= 1'b0;
      end else if (boot != '0) begin
        boot <= boot + 1'b1;
        if (boot == 5'd31) begin
          boot       <= '0;
          core_rst_n <= 1'b1;
          run        <= 1'b1;
          active     <= 1'b1;
        end
      end else begin
        if (stop || all_sent) run <= 1'b0;
        if (!run && all_done && !src_start && !src_q) active <= 1'b0;
      end
    end
  end
  assign busy_o = active || boot != '0;
  always_ff @(posedge clk_i) begin
    all_done <= n_done == n_src;
    src_q    <= src_start;
  end

  // ---- datapath ----
  logic            src_start, enc_v, dec_rdy, ch_v, out_v, fr;
  logic [P-1:0]    enc_d, flip, out_d;
  logic [P*MB-1:0] ch_d;
  logic            go;
  logic [31:0]     fe;
  logic [47:0]     be;
  logic [63:0]     sig;

  // Frames start far apart, so the comparison may take a clock
  always_ff @(posedge clk_i) all_sent <= target != '0 && n_src == target && !seed_load;
  assign go = run && !all_sent;

  nr_encoder u_enc (
    .clk_i, .rst_n_i(core_rst_n), .seed_load_i(seed_load), .seed_i(seed), .run_i(go),
    .start_o(src_start), .ready_i(dec_rdy), .valid_o(enc_v), .data_o(enc_d)
  );

  noise_gen u_noise (
    .clk_i,
    .tbl_we_i(wr_i && addr_i[7:4] == 4'h4), .tbl_addr_i(addr_i[3:0]), .tbl_data_i(wdata_i[19:0]),
    .seed_load_i(seed_load), .seed_i(seed),
    .valid_i(enc_v && core_rst_n), .bits_i(enc_d), .valid_o(ch_v), .val_o(ch_d), .flip_o(flip)
  );

  ldpc_decoder u_dec (
    .clk_i, .rst_n_i(core_rst_n), .iters_i(iters),
    .valid_i(ch_v && core_rst_n), .ready_o(dec_rdy), .data_i(ch_d), .valid_o(out_v), .data_o(out_d)
  );

  err_check u_chk (
    .clk_i, .clear_i(seed_load), .seed_load_i(seed_load), .seed_i(seed),
    .valid_i(out_v && core_rst_n), .data_i(out_d),
    .frame_o(fr), .frame_err_o(fe), .bit_err_o(be), .sig_o(sig)
  );

  // ---- counters ----
  logic            fv;
  logic [2:0]      f1 [(P + 5) / 6];
  logic [4:0]      f1b [(P + 23) / 24];
  logic [6:0]      f2;
  logic            fv2, fv3;
  always_ff @(posedge clk_i) begin
    fv <= ch_v && core_rst_n;
    for (int g = 0; g < (P + 5) / 6; g++) begin
      automatic logic [5:0] b;
      for (int i = 0; i < 6; i++) b[i] = (6*g+i < P) ? flip[(6*g+i) % P] : 1'b0;
      f1[g] <= 3'(b[0]) + 3'(b[1]) + 3'(b[2]) + 3'(b[3]) + 3'(b[4]) + 3'(b[5]);
    end
    fv2 <= fv;
    for (int g = 0; g < (P + 23) / 24; g++) begin
      automatic logic [4:0] s;
      s = '0;
      for (int i = 0; i < 4; i++) if (4*g+i < (P + 5) / 6) s += 5'(f1[(4*g+i) % ((P + 5) / 6)]);
      f1b[g] <= s;
    end
    fv3 <= fv2;
    begin
      automatic logic [6:0] s;
      s = '0;
      for (int g = 0; g < (P + 23) / 24; g++) s += 7'(f1b[g]);
      f2 <= s;
    end
    if (seed_load) begin
      n_src <= '0; n_done <= '0; cycles <= '0; raw_err <= '0;
    end else begin
      if (src_start) n_src <= n_src + 1'b1;
      if (fr) n_done <= n_done + 1'b1;
      if (active) cycles <= cycles + 1'b1;
      if (fv3) raw_err <= raw_err + 48'(f2);
    end
  end

  // ---- clock measurement ----
  logic        gate_q;
  logic [31:0] clk_cnt, clk_per_gate;
  always_ff @(posedge clk_i) begin
    gate_q <= gate_i;
    if (gate_q != gate_i) begin
      clk_cnt      <= 32'd1;
      clk_per_gate <= clk_cnt;
    end else clk_cnt <= clk_cnt + 1'b1;
    if (!rst_n_i) begin
      clk_cnt <= '0; clk_per_gate <= '0;
    end
  end

  // ---- read back, all counters sampled in the same clock ----
  logic snap;
  logic [7:0] a_q;
  always_ff @(posedge clk_i) begin
    snap <= wr_i && addr_i == 8'h06;
    if (snap) begin
      snap_fr <= n_done; snap_fe <= fe; snap_be <= be; snap_raw <= raw_err;
      snap_cyc <= cycles; snap_sig <= sig;
    end
    if (rd_i) a_q <= addr_i;
    unique case (a_q)
      8'h00:   rdata_o <= ID;
      8'h01:   rdata_o <= {8'd1, 8'(LB), 8'(FRAMES), 8'(P)};
      8'h02:   rdata_o <= {31'd0, busy_o};
      8'h03:   rdata_o <= 32'(iters);
      8'h04:   rdata_o <= seed;
      8'h05:   rdata_o <= target;
      8'h10:   rdata_o <= snap_fr;
      8'h11:   rdata_o <= snap_fe;
      8'h12:   rdata_o <= snap_be[31:0];
      8'h13:   rdata_o <= 32'(snap_be[47:32]);
      8'h14:   rdata_o <= snap_raw[31:0];
      8'h15:   rdata_o <= 32'(snap_raw[47:32]);
      8'h16:   rdata_o <= snap_cyc[31:0];
      8'h17:   rdata_o <= 32'(snap_cyc[47:32]);
      8'h18:   rdata_o <= snap_sig[31:0];
      8'h19:   rdata_o <= snap_sig[63:32];
      8'h1a:   rdata_o <= clk_per_gate;
      default: rdata_o <= '0;
    endcase
  end

endmodule
