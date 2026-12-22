// Sizes shared by the whole design. LANES checks are processed per clock.
package nr_pkg;

`ifndef LANES
  `define LANES 48
`endif

  localparam int Z      = 384;
  localparam int P      = `LANES;
  localparam int W      = Z / P;               // clocks per row and frame
  localparam int FRAMES = (P == 64) ? 5 : 4;   // frames interleaved in the pipeline
  localparam int LB     = 5;                   // a-posteriori value
  localparam int MB     = 4;                   // stored message, channel value
  localparam int NBUF   = 8;                   // frames in the channel and output buffers

  typedef struct packed {
    logic       valid;   // decode this row
    logic       first;   // first iteration of the frame
    logic       last;    // last iteration of the frame
    logic       load;    // channel values of the next frame are written now
    logic [1:0] phase;   // message strength table
    logic [1:0] step;
    logic [4:0] fw;      // frame * W + word
    logic [2:0] word;
    logic [2:0] ibuf;    // channel buffer read
    logic [2:0] obuf;    // output buffer written
  } ctl_t;

  // Sign and magnitude level of a variable-to-check message, level as a
  // thermometer code: ge[k] = magnitude reaches threshold k.
  typedef struct packed {
    logic       sgn;
    logic [2:0] ge;
  } code_t;

  // What a check sends back to all its edges
  typedef struct packed {
    logic       par;
    logic [1:0] min1;
    logic [1:0] min2;
  } chk_t;

  // Message magnitude per phase and level
  localparam logic [2:0] MAG [4][4] = '{
    '{3'd0, 3'd1, 3'd3, 3'd6},
    '{3'd0, 3'd1, 3'd2, 3'd4},
    '{3'd0, 3'd1, 3'd2, 3'd5},
    '{3'd1, 3'd2, 3'd3, 3'd6}
  };

  // Negated message, which is what is stored and subtracted
  function automatic logic signed [MB-1:0] neg_msg(logic sgn, logic [1:0] lvl, logic [1:0] ph);
    logic signed [MB-1:0] m;
    m = {1'b0, MAG[ph][lvl]};
    return sgn ? m : -m;
  endfunction

  function automatic logic [1:0] therm2bin(logic [2:0] t);
    return {t[1], t[2] | (t[0] & ~t[1])};
  endfunction

  // Code of value + 8, so that no carry is needed for the offset
  function automatic code_t to_code(logic [LB:0] v8);
    code_t c;
    c.sgn   = v8[LB] | ~|v8[LB-1:3];
    c.ge[0] = !(v8 == 6'd7 || v8 == 6'd8);
    c.ge[1] = !(v8 >= 6'd6 && v8 <= 6'd9);
    c.ge[2] = !(v8 >= 6'd4 && v8 <= 6'd11);
    if (v8[LB]) c.ge = '1;
    return c;
  endfunction

endpackage
