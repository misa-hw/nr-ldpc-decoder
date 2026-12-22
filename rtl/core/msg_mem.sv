// Check-to-variable messages of one slot, block RAM. Reads as zero when cleared.
module msg_mem
  import nr_pkg::*;
#(
  parameter int AW    = 7,
  parameter     STYLE = "block"
) (
  input  logic            clk_i,
  input  logic [AW-1:0]   raddr_i,   // cycle 1
  input  logic            clr_i,     // cycle 2
  output logic [P*MB-1:0] rd_o,      // cycle 3
  input  logic            we_i,
  input  logic [AW-1:0]   waddr_i,
  input  logic [P*MB-1:0] wd_i
);

  (* ram_style = STYLE *) logic [P*MB-1:0] mem [1 << AW];
  logic [P*MB-1:0] q;

  always_ff @(posedge clk_i) begin
    if (we_i) mem[waddr_i] <= wd_i;
    q <= mem[raddr_i];
    if (clr_i) rd_o <= '0;
    else       rd_o <= q;
  end

endmodule
