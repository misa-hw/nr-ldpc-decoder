// Hard decisions leave the slots all at once. They are stored per slot and read
// out as a stream of information bits in natural order.
module hard_out
  import nr_pkg::*;
  import sched_pkg::*;
(
  input  logic         clk_i,
  input  logic         rst_n_i,
  input  logic         we_i    [20],   // one clock ahead of wd_i
  input  logic [6:0]   waddr_i [20],
  input  logic [P-1:0] wd_i    [20],
  input  logic         frame_i,        // a frame has been written completely
  input  logic [2:0]   buf_i,          // to this buffer
  output logic         free_o,         // its buffer can be used again
  output logic         valid_o,
  output logic [P-1:0] data_o
);

  // Shifts split into words and lanes at compile time
  typedef logic [31:0][2:0] word_t;
  typedef logic [31:0][5:0] lane_t;
  function automatic word_t next_words();
    for (int c = 0; c < 32; c++) next_words[c] = 3'(int'(HARD_SHIFT[(c < 21) ? c + 1 : 0]) / P);
  endfunction
  function automatic lane_t lanes();
    for (int c = 0; c < 32; c++) lanes[c] = (c < 22) ? 6'(int'(HARD_SHIFT[c % 22]) % P) : '0;
  endfunction
  localparam word_t NEXT_W = next_words();
  localparam lane_t ROT    = lanes();

  logic [NBUF-1:0] pend;               // frames may finish out of order
  logic       run, fin;
  logic [2:0] rbuf;
  logic [4:0] col;
  logic [3:0] n;
  logic [2:0] w;

  localparam int LAT = 8;
  logic [6:0]     ra0;
  (* keep = "true" *) logic [6:0] ra [5];   // four slots each
  logic [LAT-1:0] v, h;
  logic [4:0]     slot_q [LAT];
  logic [5:0]     rot_q  [LAT];

  assign fin = run && col == 5'd21 && n == 4'(W);

  always_ff @(posedge clk_i) begin
    free_o <= 1'b0;
    if (!rst_n_i) begin
      pend <= '0; run <= 1'b0; rbuf <= '0; col <= '0; n <= '0; w <= '0;
    end else begin
      if (fin) pend[rbuf] <= 1'b0;
      if (frame_i) pend[buf_i] <= 1'b1;
      if (!run) begin
        run <= pend[rbuf];
        col <= '0;
        n   <= '0;
        w   <= 3'(HARD_SHIFT[0] / P);
      end else begin
        n <= n + 1'b1;
        w <= (w == 3'(W - 1)) ? '0 : w + 1'b1;
        if (n == 4'(W)) begin
          n   <= '0;
          col <= col + 1'b1;
          w   <= NEXT_W[col];
        end
        if (fin) begin
          run    <= 1'b0;
          rbuf   <= rbuf + 1'b1;
          free_o <= 1'b1;
        end
      end
    end
  end

  always_ff @(posedge clk_i) begin
    ra0       <= {HARD_SEL[col], rbuf, w};
    for (int g = 0; g < 5; g++) ra[g] <= ra0;
    v         <= {v[LAT-2:0], run};
    h         <= {h[LAT-2:0], n == '0};
    slot_q[0] <= HARD_SLOT[col];
    rot_q[0]  <= ROT[col];
    for (int i = 1; i < LAT; i++) begin
      slot_q[i] <= slot_q[i-1];
      rot_q[i]  <= rot_q[i-1];
    end
  end

  logic [P-1:0] q [20];
  for (genvar s = 0; s < 20; s++) begin : g_mem
    if (HARD[s][3]) begin : g_used
      (* ram_style = "block" *) logic [P-1:0] mem [128];
      logic [P-1:0] q1, q2;
      logic         we, e1, e2, e3;
      logic [6:0]   wa;
      always_ff @(posedge clk_i) begin
        we <= we_i[s];
        wa <= waddr_i[s];
        e1 <= v[0];                        // own copies
        e2 <= e1;
        e3 <= e2;
        if (we) mem[wa] <= wd_i[s];
        if (e1) q1   <= mem[ra[s/4]];
        if (e2) q2   <= q1;
        if (e3) q[s] <= q2;
      end
    end else begin : g_none
      assign q[s] = '0;
    end
  end

  // 20:1 in three steps, the slots are spread over the whole chip
  logic [P-1:0] m1 [5], m2, m2x, m3;
  logic         top;
  always_ff @(posedge clk_i) begin
    for (int g = 0; g < 5; g++) m1[g] <= q[4*g + int'(slot_q[4][1:0])];
    m2  <= m1[{1'b0, slot_q[5][3:2]}];
    m2x <= m1[4];
    top <= slot_q[5][4];
    m3  <= top ? m2x : m2;
  end

  aligner u_align (
    .clk_i, .valid_i(v[LAT-1]), .head_i(h[LAT-1]), .rot_i(rot_q[LAT-1]), .data_i(m3),
    .valid_o, .data_o
  );

endmodule
