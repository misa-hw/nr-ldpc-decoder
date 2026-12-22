// Marsaglia xorshift128, 32 bits per enable, period 2^128 - 1. One LUT per bit.
module xs128 #(
  parameter int ID = 0
) (
  input  logic        clk_i,
  input  logic        load_i,
  input  logic [31:0] seed_i,
  input  logic        en_i,
  output logic [31:0] q_o
);

  function automatic logic [31:0] mix(logic [31:0] v);
    logic [31:0] z;
    z = v;
    z = (z ^ (z >> 16)) * 32'h85ebca6b;
    z = (z ^ (z >> 13)) * 32'hc2b2ae35;
    return z ^ (z >> 16);
  endfunction

  localparam logic [31:0] KX = mix(32'(4*ID + 1));
  localparam logic [31:0] KY = mix(32'(4*ID + 2));
  localparam logic [31:0] KZ = mix(32'(4*ID + 3));
  localparam logic [31:0] KW = mix(32'(4*ID + 4)) | 32'd1;

  logic [31:0] x, y, z, w, t;
  (* keep = "true" *) logic load;      // own copy, there are many generators
  assign t   = x ^ (x << 11);
  assign q_o = w;

  always_ff @(posedge clk_i) begin
    load <= load_i;
    if (load) begin
      x <= seed_i ^ KX;
      y <= KY;
      z <= KZ;
      w <= KW;
    end else if (en_i) begin
      x <= y;
      y <= z;
      z <= w;
      w <= w ^ (w >> 19) ^ t ^ (t >> 8);
    end
  end

endmodule
