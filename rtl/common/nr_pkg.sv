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
  localparam int CNU_LAT = 5;                  // clocks through a check node
  localparam int NBUF   = 8;                   // frames in the channel and output buffers

  typedef struct packed {
    logic       valid;   // decode this row
    logic       first;   // first iteration of the frame
    logic       last;    // last iteration of the frame
    logic       load;    // channel values of the next frame are written now
    logic [1:0] phase;   // message strength table
    logic [1:0] step;
    logic [4:0] fw;      // frame * W + word
    logic [2:0] fr;      // frame position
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

  // Values travel with a fixed offset that keeps them positive, which removes all
  // sign extension: value + 16 and message + 8 add up to a sum with offset 24.
  localparam int QB = LB + 1;

  function automatic logic [QB-1:0] bias_sub(logic [LB-1:0] l, logic [MB-1:0] n);
    return QB'({~l[LB-1], l[LB-2:0]}) + QB'({~n[MB-1], n[MB-2:0]});
  endfunction

  function automatic code_t to_code(logic [QB-1:0] u);
    code_t c;
    c.sgn   = u < 6'd24;
    c.ge[0] = !(u == 6'd23 || u == 6'd24);
    c.ge[1] = !(u >= 6'd22 && u <= 6'd25);
    c.ge[2] = !(u >= 6'd20 && u <= 6'd27);
    return c;
  endfunction

endpackage
