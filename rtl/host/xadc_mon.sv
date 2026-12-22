// Die temperature (16 samples averaged) and core voltage from the on-chip ADC, with
// the lowest and highest voltage seen since the last clear. If the ADC stops, the
// temperature reads 0 after 1.3 ms.
module xadc_mon (
  input  logic        clk_i,
  input  logic        rst_n_i,
  output logic [15:0] temp_o,
  output logic [15:0] vccint_o,
  input  logic        clear_i,
  output logic [15:0] vmin_o,
  output logic [15:0] vmax_o
);

  logic [4:0]  ch;
  logic        eoc, drdy;
  logic [15:0] d;
  logic [6:0]  ch_q;
  logic [15:0] age;

  XADC #(
    .INIT_40(16'h1000),          // average 16
    .INIT_41(16'h21A0),          // continuous sequence, no alarms
    .INIT_42(16'h0400),
    .INIT_48(16'h0300),          // temperature, VCCINT
    .INIT_49(16'h0000),
    .INIT_4A(16'h0100)
  ) u_xadc (
    .DCLK(clk_i), .RESET(!rst_n_i), .DEN(eoc), .DADDR({2'b00, ch}), .DWE(1'b0), .DI(16'h0),
    .DO(d), .DRDY(drdy), .CHANNEL(ch), .EOC(eoc), .EOS(), .BUSY(),
    .CONVST(1'b0), .CONVSTCLK(1'b0), .VP(1'b0), .VN(1'b0), .VAUXP(16'h0), .VAUXN(16'h0),
    .ALM(), .OT(), .MUXADDR(), .JTAGBUSY(), .JTAGLOCKED(), .JTAGMODIFIED()
  );

  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      temp_o <= '0; vccint_o <= '0; ch_q <= '0; age <= '0;
    end else begin
      age <= (drdy && ch_q == 7'd0) ? '0 : age + 1'b1;
      if (eoc) ch_q <= {2'b00, ch};
      if (drdy && ch_q == 7'd0) temp_o <= d;
      else if (age == '1)       temp_o <= '0;
      if (drdy && ch_q == 7'd1) vccint_o <= d;
    end
    if (!rst_n_i || clear_i) begin
      vmin_o <= '1; vmax_o <= '0;
    end else if (drdy && ch_q == 7'd1) begin
      if (d < vmin_o) vmin_o <= d;
      if (d > vmax_o) vmax_o <= d;
    end
  end

endmodule
