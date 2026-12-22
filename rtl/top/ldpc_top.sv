// QMTech Wukong V3: 50 MHz oscillator, USB serial port, two LEDs.
module ldpc_top (
  input  logic       clk50_i,
  input  logic       uart_rx_i,
  output logic       uart_tx_o,
  output logic [1:0] led_o
);

  logic        clk_host, clk_mmcm, clk_core, clk_early, locked, rst_host_n, rst_core_n;
  logic        rst_bench_n, rst_hif_n;
  logic        wr, rd, busy;
  logic [7:0]  addr;
  logic [31:0] wdata, rdata;
  logic [15:0] temp, vccint, vmin, vmax, limit, limit_wd;
  logic        vclear;
  logic        clk_dp, dp_ce, hot, hot_core, limit_we;

  clk_wiz_core u_clk (.clk_in1(clk50_i), .clk_host(clk_host), .clk_core(clk_mmcm), .clk_early(clk_early),
    .reset(1'b0), .locked(locked));

  (* keep = "true" *) logic dp_ce_q;

  // Plain and gated copy of the core clock, from the same MMCM output
  BUFG   u_buf_core (.I(clk_mmcm), .O(clk_core));
  BUFGCE u_buf_dp   (.I(clk_mmcm), .CE(dp_ce_q), .O(clk_dp));

  // The enable has to be there before the edge enters the clock tree, and its own
  // clock comes out of that tree. Launching it 1/8 period early makes up for this.
  always_ff @(posedge clk_early) dp_ce_q <= dp_ce;

  xpm_cdc_async_rst #(.DEST_SYNC_FF(4), .RST_ACTIVE_HIGH(0)) u_rst_host (
    .src_arst(locked), .dest_clk(clk_host), .dest_arst(rst_host_n)
  );
  xpm_cdc_async_rst #(.DEST_SYNC_FF(4), .RST_ACTIVE_HIGH(0)) u_rst_core (
    .src_arst(locked), .dest_clk(clk_core), .dest_arst(rst_core_n)
  );

  // The reset spreads over a long way, give it its own clock cycle
  always_ff @(posedge clk_core) begin
    rst_bench_n <= rst_core_n;
    rst_hif_n   <= rst_core_n;
  end

  xadc_mon u_xadc (.clk_i(clk_host), .rst_n_i(rst_host_n), .temp_o(temp), .vccint_o(vccint),
    .clear_i(vclear), .vmin_o(vmin), .vmax_o(vmax));

  thermal_guard u_guard (
    .clk_i(clk_host), .rst_n_i(rst_host_n), .temp_i(temp),
    .we_i(limit_we), .limit_i(limit_wd), .limit_o(limit), .hot_o(hot)
  );
  xpm_cdc_single #(.DEST_SYNC_FF(3), .SRC_INPUT_REG(0)) u_hot (
    .src_clk(1'b0), .src_in(hot), .dest_clk(clk_core), .dest_out(hot_core)
  );

  // 10 Hz reference gate from the crystal, used to measure the core clock
  logic [22:0] gate_cnt;
  logic        gate, gate_core;
  always_ff @(posedge clk_host) begin
    if (!rst_host_n) begin
      gate_cnt <= '0; gate <= 1'b0;
    end else if (gate_cnt == 23'd4_999_999) begin
      gate_cnt <= '0; gate <= !gate;
    end else gate_cnt <= gate_cnt + 1'b1;
  end
  xpm_cdc_single #(.DEST_SYNC_FF(3), .SRC_INPUT_REG(0)) u_gate (
    .src_clk(1'b0), .src_in(gate), .dest_clk(clk_core), .dest_out(gate_core)
  );

  host_if u_host (
    .clk_i(clk_host), .rst_n_i(rst_host_n), .rx_i(uart_rx_i), .tx_o(uart_tx_o),
    .temp_i(temp), .vccint_i(vccint), .limit_i(limit), .hot_i(hot), .limit_we_o(limit_we), .limit_o(limit_wd),
    .vrange_i({vmax, vmin}), .vclear_o(vclear),
    .core_clk_i(clk_core), .core_rst_n_i(rst_hif_n), .core_wr_o(wr), .core_rd_o(rd),
    .core_addr_o(addr), .core_wdata_o(wdata), .core_rdata_i(rdata)
  );

  bench_core u_bench (
    .clk_i(clk_core), .clk_dp_i(clk_dp), .dp_ce_o(dp_ce), .hot_i(hot_core),
    .rst_n_i(rst_bench_n), .wr_i(wr), .rd_i(rd), .addr_i(addr),
    .wdata_i(wdata), .gate_i(gate_core), .rdata_o(rdata), .busy_o(busy)
  );

  logic busy_host;
  xpm_cdc_single #(.DEST_SYNC_FF(3), .SRC_INPUT_REG(0)) u_busy (
    .src_clk(1'b0), .src_in(busy), .dest_clk(clk_host), .dest_out(busy_host)
  );
  always_ff @(posedge clk_host) led_o <= ~{busy_host, gate};

endmodule
