// 8N1 receiver, 16x oversampling, majority vote of three samples per bit.
module uart_rx (
  input  logic       clk_i,
  input  logic       rst_n_i,
  input  logic       tick16_i,
  input  logic       rx_i,
  output logic [7:0] data_o,
  output logic       valid_o,
  output logic       ferr_o
);

  typedef enum logic [1:0] {S_IDLE, S_START, S_DATA, S_STOP} state_e;

  state_e     state;
  logic       rx_s;
  logic       armed;
  logic [3:0] cnt;
  logic [2:0] bitn;
  logic [2:0] vote;
  logic [7:0] shreg;
  logic       bit_v;

  xpm_cdc_single #(
    .DEST_SYNC_FF   (2),
    .INIT_SYNC_FF   (0),
    .SIM_ASSERT_CHK (0),
    .SRC_INPUT_REG  (0)
  ) u_sync (
    .src_clk  (1'b0),
    .src_in   (rx_i),
    .dest_clk (clk_i),
    .dest_out (rx_s)
  );

  assign bit_v = (vote[0] & vote[1]) | (vote[1] & vote[2]) | (vote[0] & vote[2]);

  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      state   <= S_IDLE;
      armed   <= 1'b0;
      cnt     <= '0;
      bitn    <= '0;
      vote    <= '1;
      shreg   <= '0;
      data_o  <= '0;
      valid_o <= 1'b0;
      ferr_o  <= 1'b0;
    end else begin
      valid_o <= 1'b0;
      ferr_o  <= 1'b0;
      if (tick16_i) begin
        vote <= {vote[1:0], rx_s};
        unique case (state)
          S_IDLE: begin
            if (rx_s) armed <= 1'b1;
            if (armed && !rx_s) begin
              state <= S_START;
              cnt   <= '0;
            end
          end
          S_START: begin
            cnt <= cnt + 1'b1;
            if (cnt == 4'd8) begin
              cnt  <= '0;
              bitn <= '0;
              state <= bit_v ? S_IDLE : S_DATA;
            end
          end
          S_DATA: begin
            cnt <= cnt + 1'b1;
            if (cnt == 4'd15) begin
              shreg <= {bit_v, shreg[7:1]};
              bitn  <= bitn + 1'b1;
              if (bitn == 3'd7) state <= S_STOP;
            end
          end
          S_STOP: begin
            cnt <= cnt + 1'b1;
            if (cnt == 4'd15) begin
              data_o  <= shreg;
              valid_o <= bit_v;
              ferr_o  <= !bit_v;
              armed   <= bit_v;
              state   <= S_IDLE;
            end
          end
          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
