// Fractional NCO, one-cycle tick at 16x the baud rate.
module baud_gen #(
  parameter int unsigned CLK_HZ = 100_000_000,
  parameter int unsigned BAUD   = 1_000_000
) (
  input  logic clk_i,
  input  logic rst_n_i,
  output logic tick16_o
);

  localparam int unsigned ACC_W = 24;
  localparam logic [ACC_W:0] INC =
    (ACC_W+1)'((longint'(BAUD) * 16 * (longint'(1) << ACC_W) + CLK_HZ / 2) / CLK_HZ);

  logic [ACC_W:0] acc;

  always_ff @(posedge clk_i) begin
    if (!rst_n_i) begin
      acc <= '0;
    end else begin
      acc <= {1'b0, acc[ACC_W-1:0]} + INC;
    end
  end

  assign tick16_o = acc[ACC_W];

endmodule
