// Schedule: for each time step, for each interleaved frame, W words. The pipeline
// never waits. A frame position either decodes, takes the next frame's channel
// values during its last iteration, or idles.
module seq_ctl
  import nr_pkg::*;
(
  input  logic       clk_i,
  input  logic       rst_n_i,
  input  logic [5:0] iters_i,
  input  logic       stop_i,        // finish early once decisions are stable
  input  logic [FRAMES-1:0] stable_i, // no decision changed in the frame's last four rows
  input  logic       avail_i,       // a complete frame is waiting in the channel buffer
  output logic       take_o,        // it is assigned to a frame position
  output ctl_t       ctl_o,
  output logic       iter_o         // one pulse per finished iteration
);

  localparam int FW = $clog2(FRAMES);

  logic [1:0]    step;
  logic [FW-1:0] fr;
  logic [2:0]    word;
  logic [4:0]    fw;
  logic          end_row, end_it, end_q, end_q2;
  logic [FW-1:0] fr_e, fr_q, fr_q2;
  logic          e_load, e_last, c_last, c_first, c_late, c_stop;
  logic [2:0]    e_ibuf;
  logic [5:0]    e_it, iters_q;

  logic          busy [FRAMES], load [FRAMES], last [FRAMES], first [FRAMES];
  logic [1:0]    phase [FRAMES];
  logic [5:0]    it   [FRAMES];
  logic [2:0]    ibuf [FRAMES], obuf [FRAMES];
  logic [2:0]    seq;

  assign end_row = word == 3'(W - 1);

  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      step <= '0; fr <= '0; word <= '0; fw <= '0;
    end else begin
      word <= end_row ? '0 : word + 1'b1;
      fw   <= (end_row && fr == FW'(FRAMES - 1)) ? '0 : fw + 1'b1;
      if (end_row) begin
        fr <= (fr == FW'(FRAMES - 1)) ? '0 : fr + 1'b1;
        if (fr == FW'(FRAMES - 1)) step <= step + 1'b1;
      end
    end
  end

  // The frame's next row starts much later, so the update takes four short steps:
  // pick its state, advance it, compare, decide whether the next iteration loads
  logic       nxt_last, nxt_busy, nxt_first, nxt_late;
  logic [5:0] last_it;
  logic [5:0] late_it;

  always_ff @(posedge clk_i) begin
    end_it <= end_row && step == 2'd3;
    fr_e   <= fr;
    e_load <= load[fr];
    e_last <= last[fr];
    e_ibuf <= ibuf[fr];
    e_it   <= it[fr] + 1'b1;
    end_q  <= end_it;
    fr_q   <= fr_e;
    iter_o <= end_it && busy[fr_e];
    end_q2 <= end_q;
    fr_q2  <= fr_q;
    take_o <= 1'b0;
    iters_q   <= iters_i;
    last_it   <= iters_q - 1'b1;
    late_it   <= (iters_q > 6'd4) ? iters_q - 6'd4 : '0;
    nxt_busy  <= busy[fr_q];
    c_last    <= e_load ? last_it == '0 : e_it == last_it;
    c_first   <= e_load;
    c_late    <= e_load ? late_it == '0 : e_it >= late_it;
    c_stop    <= stop_i && !e_load && e_it > 6'd1;
    nxt_last  <= !busy[fr_q] || c_last || (c_stop && stable_i[fr_q]);
    nxt_first <= c_first;
    nxt_late  <= c_late;
    if (!rst_n_i) begin
      end_it <= 1'b0;
      end_q <= 1'b0;
      end_q2 <= 1'b0;
      seq   <= '0;
      for (int f = 0; f < FRAMES; f++) begin
        busy[f] <= 1'b0; load[f] <= 1'b0; last[f] <= 1'b0; first[f] <= 1'b0;
        it[f] <= '0; phase[f] <= '0; ibuf[f] <= '0; obuf[f] <= '0;
      end
    end else begin
      if (end_it) begin
        it[fr_e] <= e_load ? '0 : e_it;
        if (e_load)      busy[fr_e] <= 1'b1;
        else if (e_last) busy[fr_e] <= 1'b0;
        if (e_load)      obuf[fr_e] <= e_ibuf;
      end
      if (end_q2) begin
        last[fr_q2]  <= nxt_busy && nxt_last;
        first[fr_q2] <= nxt_first;
        load[fr_q2]  <= nxt_last && avail_i;
        phase[fr_q2] <= nxt_last ? 2'd3 : nxt_first ? 2'd0 : nxt_late ? 2'd2 : 2'd1;
        if (nxt_last && avail_i) begin
          take_o      <= 1'b1;
          ibuf[fr_q2] <= seq;
          seq         <= seq + 1'b1;
        end
      end
    end
  end

  always_ff @(posedge clk_i) begin
    ctl_o.valid <= rst_n_i && busy[fr];
    ctl_o.load  <= rst_n_i && load[fr];
    ctl_o.first <= first[fr];
    ctl_o.last  <= last[fr];
    ctl_o.phase <= phase[fr];
    ctl_o.step  <= step;
    ctl_o.fw    <= fw;
    ctl_o.word  <= word;
    ctl_o.fr    <= 3'(fr);
    ctl_o.ibuf  <= ibuf[fr];
    ctl_o.obuf  <= obuf[fr];
  end

endmodule
