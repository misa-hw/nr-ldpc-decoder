// UART register access:  'R' a -> d3 d2 d1 d0    'W' a d3 d2 d1 d0 -> 'K'
// Addresses from 0x80 stay in this clock domain, the rest goes to the core domain.
module host_if #(
  parameter int unsigned CLK_HZ = 50_000_000,
  parameter int unsigned BAUD   = 1_000_000
) (
  input  logic        clk_i,
  input  logic        rst_n_i,
  input  logic        rx_i,
  output logic        tx_o,
  input  logic [15:0] temp_i,
  input  logic [15:0] vccint_i,
  input  logic [15:0] limit_i,
  input  logic        hot_i,
  input  logic [31:0] vrange_i,            // highest and lowest VCCINT
  output logic        vclear_o,
  output logic        limit_we_o,
  output logic [15:0] limit_o,

  input  logic        core_clk_i,
  input  logic        core_rst_n_i,
  output logic        core_wr_o,
  output logic        core_rd_o,
  output logic [7:0]  core_addr_o,
  output logic [31:0] core_wdata_o,
  input  logic [31:0] core_rdata_i
);

  typedef enum logic [2:0] {S_IDLE, S_ARGS, S_EXEC, S_BUS, S_TX, S_TXW} state_e;
  state_e      state;
  logic        tick16, rx_valid, tx_valid, tx_ready;
  logic [7:0]  rx_data, tx_data, addr;
  logic        is_wr;
  logic [2:0]  n;
  logic [31:0] data;
  logic [15:0] timeout;

  logic        req, req_done, rsp;
  logic [31:0] rsp_data;

  baud_gen #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_baud (.clk_i, .rst_n_i, .tick16_o(tick16));
  uart_rx u_rx (.clk_i, .rst_n_i, .tick16_i(tick16), .rx_i, .data_o(rx_data), .valid_o(rx_valid), .ferr_o());
  uart_tx u_tx (.clk_i, .rst_n_i, .tick16_i(tick16), .data_i(tx_data), .valid_i(tx_valid), .ready_o(tx_ready), .tx_o);

  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      state <= S_IDLE; tx_valid <= 1'b0; req <= 1'b0; n <= '0; is_wr <= 1'b0;
      addr <= '0; data <= '0; tx_data <= '0; timeout <= '0;
    end else begin
      timeout <= (state == S_IDLE || rx_valid) ? '0 : timeout + 1'b1;
      unique case (state)
        S_IDLE: if (rx_valid && (rx_data == "R" || rx_data == "W")) begin
          is_wr <= rx_data == "W";
          n     <= '0;
          state <= S_ARGS;
        end
        S_ARGS: if (rx_valid) begin
          n <= n + 1'b1;
          if (n == '0) addr <= rx_data;
          else         data <= {data[23:0], rx_data};
          if (n == (is_wr ? 3'd4 : 3'd0)) state <= S_EXEC;
        end else if (&timeout) state <= S_IDLE;
        S_EXEC: begin
          n <= '0;
          if (addr[7]) begin
            if (!is_wr)
              unique case (addr[1:0])
                2'd0: data <= 32'(temp_i);
                2'd1: data <= 32'(vccint_i);
                2'd2: data <= {15'd0, hot_i, limit_i};
                2'd3: data <= vrange_i;
              endcase
            state <= S_TX;
          end else begin
            req   <= 1'b1;
            state <= S_BUS;
          end
        end
        S_BUS: begin
          if (req_done) req <= 1'b0;
          if (rsp) begin
            data  <= rsp_data;
            state <= S_TX;
          end
        end
        S_TX: if (tx_ready) begin
          tx_data  <= is_wr ? "K" : data[31:24];
          tx_valid <= 1'b1;
          state    <= S_TXW;
        end
        S_TXW: begin
          tx_valid <= 1'b0;
          if (!tx_valid) begin
            data  <= {data[23:0], 8'h00};
            n     <= n + 1'b1;
            state <= (is_wr || n == 3'd3) ? S_IDLE : S_TX;
          end
        end
        default: state <= S_IDLE;
      endcase
    end
  end

  // Address 0x82: temperature limit, 0x83: any write clears the voltage range
  always_ff @(posedge clk_i) begin
    limit_we_o <= rst_n_i && state == S_EXEC && is_wr && addr == 8'h82;
    limit_o    <= data[15:0];
    vclear_o   <= rst_n_i && state == S_EXEC && is_wr && addr == 8'h83;
  end

  // CDC: one outstanding access, request and answer each through a handshake
  logic [40:0] c_req;
  logic        c_req_v, c_rsp_v, c_rsp_rcv;
  logic [6:0]  c_dly;
  logic [31:0] c_rdata;

  xpm_cdc_handshake #(.DEST_EXT_HSK(0), .DEST_SYNC_FF(3), .SRC_SYNC_FF(3), .WIDTH(41)) u_req (
    .src_clk(clk_i), .src_in({is_wr, addr, data}), .src_send(req), .src_rcv(req_done),
    .dest_clk(core_clk_i), .dest_out(c_req), .dest_req(c_req_v), .dest_ack(1'b0)
  );
  xpm_cdc_handshake #(.DEST_EXT_HSK(0), .DEST_SYNC_FF(3), .SRC_SYNC_FF(3), .WIDTH(32)) u_rsp (
    .src_clk(core_clk_i), .src_in(c_rdata), .src_send(c_rsp_v), .src_rcv(c_rsp_rcv),
    .dest_clk(clk_i), .dest_out(rsp_data), .dest_req(rsp), .dest_ack(1'b0)
  );

  always_ff @(posedge core_clk_i) begin
    core_wr_o <= 1'b0;
    core_rd_o <= 1'b0;
    if (!core_rst_n_i) begin
      c_rsp_v <= 1'b0; c_dly <= '0; core_addr_o <= '0; core_wdata_o <= '0; c_rdata <= '0;
    end else begin
      c_dly <= {c_dly[5:0], c_req_v};
      if (c_req_v) begin
        core_wr_o    <= c_req[40];
        core_rd_o    <= !c_req[40];
        core_addr_o  <= c_req[39:32];
        core_wdata_o <= c_req[31:0];
      end
      if (c_dly[6]) begin
        c_rdata <= core_rdata_i;
        c_rsp_v <= 1'b1;
      end else if (c_rsp_rcv) c_rsp_v <= 1'b0;
    end
  end

endmodule
