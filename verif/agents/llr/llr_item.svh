// One received codeword and what the reference decoder makes of it.
class llr_item extends uvm_sequence_item;

  rand int unsigned seed;
  rand int          ebn0_x100;
  rand int          gap_pct;       // idle clocks between words
  rand int          pause;         // idle clocks before the frame
  int               iters = 10;
  bit               early;          // early stop

  bit [255:0]       llr [];
  bit [63:0]        expected [];
  int               errors;
  int               used;           // iterations needed

  constraint c_snr   {ebn0_x100 dist {[0:300] := 2, [350:410] := 5, [420:600] := 2, [800:1200] := 1};}
  constraint c_gap   {gap_pct dist {0 := 5, [1:20] := 2, [50:90] := 1};}
  constraint c_pause {pause dist {0 := 6, [1:50] := 2, [500:4000] := 1};}

  `uvm_object_utils_begin(llr_item)
    `uvm_field_int(seed, UVM_DEFAULT)
    `uvm_field_int(ebn0_x100, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(gap_pct, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(pause, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(iters, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(errors, UVM_DEFAULT | UVM_DEC)
  `uvm_object_utils_end

  function new(string name = "llr_item");
    super.new(name);
  endfunction

  function void compute();
    errors = nr_dpi_frame(seed, ebn0_x100, iters, int'(early));
    if (errors < 0) `uvm_fatal("DPI", "reference encoder failed")
    used     = nr_dpi_iters();
    llr      = new [25 * W];
    expected = new [22 * W];
    foreach (llr[i]) nr_dpi_llr(2 + i / W, i % W, llr[i]);
    foreach (expected[i]) nr_dpi_expect(i, expected[i]);
  endfunction

endclass
