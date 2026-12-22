// 8N1 transmitter, bit period of 16 ticks.
module uart_tx (
  input  logic       clk_i,
  input  logic       rst_n_i,
  input  logic       tick16_i,
  input  logic [7:0] data_i,
  input  logic       valid_i,
  output logic       ready_o,
  output logic       tx_o
);

  logic [9:0] shreg;
  logic [3:0] bitn;
  logic [3:0] cnt;
  logic       busy;

  assign ready_o = !busy;

  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      shreg <= '1;
      bitn  <= '0;
      cnt   <= '0;
      busy  <= 1'b0;
      tx_o  <= 1'b1;
    end else begin
      if (!busy) begin
        if (valid_i) begin
          shreg <= {1'b1, data_i, 1'b0};
          bitn  <= '0;
          cnt   <= '0;
          busy  <= 1'b1;
        end
      end else if (tick16_i) begin
        tx_o <= shreg[0];
        cnt  <= cnt + 1'b1;
        if (cnt == 4'd15) begin
          shreg <= {1'b1, shreg[9:1]};
          bitn  <= bitn + 1'b1;
          if (bitn == 4'd9) busy <= 1'b0;
        end
      end
    end
  end

endmodule
