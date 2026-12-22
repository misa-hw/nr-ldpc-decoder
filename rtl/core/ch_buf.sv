// Channel values of the waiting frames: six block RAM buses for the slots and a
// small memory for the row 4 parity column.
module ch_buf
  import nr_pkg::*;
  import sched_pkg::*;
(
  input  logic            clk_i,
  input  logic            rst_n_i,
  // P values per clock, columns 2 to 26 in order, each already in the check
  // order of the row that uses it first
  input  logic            valid_i,
  input  logic [P*MB-1:0] data_i,
  output logic            frame_o,          // a complete frame was written
  // slot side
  input  ctl_t            rctl_i,
  output logic [P*MB-1:0] bus_o [6],        // 4 clocks after rctl_i
  // row 4
  input  ctl_t            ctl0_i,
  output code_t           par_o [P]         // 5 clocks after ctl0_i
);

  logic [4:0] col;
  logic [2:0] word, wbuf;

  always_ff @(posedge clk_i) begin
    frame_o <= 1'b0;
    if (!rst_n_i) begin
      col  <= 5'd2;
      word <= '0;
      wbuf <= '0;
    end else if (valid_i) begin
      word <= word + 1'b1;
      if (word == 3'(W - 1)) begin
        word <= '0;
        col  <= col + 1'b1;
        if (col == 5'd26) begin
          col     <= 5'd2;
          wbuf    <= wbuf + 1'b1;
          frame_o <= 1'b1;
        end
      end
    end
  end

  logic [6:0]      we_q;
  logic [7:0]      wa_q;
  logic [P*MB-1:0] d_q;

  always_ff @(posedge clk_i) begin
    for (int b = 0; b < 7; b++) we_q[b] <= valid_i && COL_BUS[col] == 3'(b);
    wa_q  <= {COL_WIN[col], wbuf, word};
    d_q   <= data_i;
  end

  for (genvar b = 0; b < 6; b++) begin : g_bus
    (* ram_style = "block" *) logic [P*MB-1:0] mem [256];
    logic [P*MB-1:0] q, q2, d1, d;
    logic [7:0]      wa1, wa, ra_q;
    logic            we1, we, re_q, re_q2, re_q3;
    always_ff @(posedge clk_i) begin
      we1 <= we_q[b];                      // own copies next to the memory
      wa1 <= wa_q;
      d1  <= d_q;
      we  <= we1;
      wa  <= wa1;
      d   <= d1;
      if (we) mem[wa] <= d;
      ra_q  <= {rctl_i.step, rctl_i.ibuf, rctl_i.word};
      re_q  <= rctl_i.load;                // read only when needed, saves power
      re_q2 <= re_q;
      re_q3 <= re_q2;
      if (re_q)  q  <= mem[ra_q];
      if (re_q2) q2 <= q;
      if (re_q3) bus_o[b] <= q2;
    end
  end

  // Column 26 only ever feeds row 4, so its sign and level are all that is kept.
  // Groups of 12 lanes with their own control registers keep the fan-out low.
  for (genvar g = 0; g < (P + 11) / 12; g++) begin : g_par
    localparam int N = (P - 12*g < 12) ? P - 12*g : 12;
    (* ram_style = "distributed" *) logic [N*3-1:0] pmem [64];
    (* ram_style = "distributed" *) logic [N*3-1:0] pcur [32];
    logic [N*3-1:0] pd, pq, pr2, pr3;
    (* shreg_extract = "no" *) logic [N*3-1:0] pr;
    (* keep = "true" *) logic [5:0] pra, wa;
    (* keep = "true" *) logic [4:0] pwa, pwa_q, cra;
    (* keep = "true" *) logic       we, pwe, pwe_q;

    always_ff @(posedge clk_i) begin
      we <= we_q[6];
      wa <= wa_q[5:0];
      for (int k = 0; k < N; k++) begin
        automatic code_t c;
        c = to_code(bias_sub('0, d_q[MB*(12*g+k) +: MB]));
        pd[3*k +: 3] <= {c.sgn, therm2bin(c.ge)};
      end
      if (we) pmem[wa] <= pd;
      pra   <= {ctl0_i.ibuf, ctl0_i.word};
      pwe   <= ctl0_i.load && ctl0_i.step == 2'd3;
      pwa   <= ctl0_i.fw;
      pq    <= pmem[pra];
      pwe_q <= pwe;
      pwa_q <= pwa;
      if (pwe_q) pcur[pwa_q] <= pq;
      cra   <= ctl0_i.fw;
      pr    <= pcur[cra];
      pr2   <= pr;
      pr3   <= pr2;
      for (int k = 0; k < N; k++) begin
        par_o[12*g+k].sgn <= pr3[3*k+2];
        par_o[12*g+k].ge  <= {&pr3[3*k +: 2], pr3[3*k+1], |pr3[3*k +: 2]};
      end
    end
  end

endmodule
