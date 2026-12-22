// A-posteriori values written by one slot and read by the next, with the cyclic
// alignment between the two rows. Lanes that wrap around need the following word,
// so they get their own address; the rest is one 4:1 multiplexer per bit.
module post_mem
  import nr_pkg::*;
#(
  parameter logic            DEEP_M  = 1'b0,
  parameter logic [3:0][8:0] DIST_M  = '0,
  parameter logic [3:0]      RREG_M  = '0,
  parameter logic [3:0]      FIRST_M = '0
) (
  input  logic                 clk_i,
  input  ctl_t                 ctl_i,     // cycle 0
  output logic [P-1:0][LB-1:0] rd_o,      // cycle 3
  input  logic                 we_i,
  input  logic [5:0]           waddr_i,
  input  logic [P-1:0][LB-1:0] wd_i
);

  localparam int AW = DEEP_M ? 6 : 5;

  // Lanes that read the same address sequence share one address register
  function automatic logic [3:0] wrap(int lane);
    for (int t = 0; t < 4; t++) wrap[t] = lane < (int'(DIST_M[t]) % P);
  endfunction
  function automatic int leader(int lane);
    for (int k = 0; k < P; k++) if (wrap(k) == wrap(lane)) return k;
    return lane;
  endfunction
  function automatic int members(int lead);
    members = 0;
    for (int k = 0; k < P; k++) if (leader(k) == lead) members++;
  endfunction
  function automatic int member(int lead, int n);
    automatic int c = 0;
    for (int k = 0; k < P; k++)
      if (leader(k) == lead) begin
        if (c == n) return k;
        c++;
      end
    return 0;
  endfunction

  // Read address of a group for every step and pipeline position
  typedef logic [127:0][AW-1:0] tab_t;
  function automatic tab_t addr_table(int lane);
    for (int i = 0; i < 128; i++) begin
      automatic int st, fw, w;
      st = i / 32;
      fw = i % 32;
      w  = fw % W + int'(DIST_M[st]) / P + int'(lane < (int'(DIST_M[st]) % P));
      if (w >= W) w -= W;
      addr_table[i] = AW'(32 * int'(RREG_M[st]) + ((fw < W * FRAMES) ? fw - fw % W + w : 0));
    end
  endfunction

  logic [P-1:0][LB-1:0] mq;

  for (genvar g = 0; g < P; g++) begin : g_grp
    if (leader(g) == g) begin : g_lead
      localparam int N = members(g);
      logic [AW-1:0]   ra;
      logic [N*LB-1:0] wv, q;
      (* ram_style = "distributed" *) logic [N*LB-1:0] mem [1 << AW];

      localparam tab_t TAB = addr_table(g);

      always_ff @(posedge clk_i) ra <= TAB[{ctl_i.step, ctl_i.fw}];
      for (genvar n = 0; n < N; n++) begin : g_l
        localparam int K = member(g, n);
        assign wv[n*LB +: LB] = wd_i[K];
        assign mq[K] = q[n*LB +: LB];
      end
      always_ff @(posedge clk_i) begin
        if (we_i) mem[waddr_i[AW-1:0]] <= wv;
        q <= mem[ra];
      end
    end
  end

  // Replicated select registers keep the fan-out local
  localparam int SEL_LANES = 8;
  logic [1:0] step_q1;
  logic       first_q1;
  always_ff @(posedge clk_i) begin
    step_q1  <= ctl_i.step;
    first_q1 <= ctl_i.first && FIRST_M[ctl_i.step];
  end
  for (genvar b = 0; b < (P + SEL_LANES - 1) / SEL_LANES; b++) begin : g_al
    (* keep = "true" *) logic [1:0] sel;
    (* keep = "true" *) logic       clr;
    always_ff @(posedge clk_i) begin
      sel <= step_q1;
      clr <= first_q1;
    end
    for (genvar n = 0; n < SEL_LANES; n++) begin : g_n
      localparam int K = b * SEL_LANES + n;
      if (K < P) begin : g_k
        always_ff @(posedge clk_i)
          if (clr) rd_o[K] <= '0;
          else case (sel)
            2'd0: rd_o[K] <= mq[(K + int'(DIST_M[0])) % P];
            2'd1: rd_o[K] <= mq[(K + int'(DIST_M[1])) % P];
            2'd2: rd_o[K] <= mq[(K + int'(DIST_M[2])) % P];
            default: rd_o[K] <= mq[(K + int'(DIST_M[3])) % P];
          endcase
      end
    end
  end

endmodule
