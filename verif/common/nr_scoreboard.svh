`uvm_analysis_imp_decl(_in)
`uvm_analysis_imp_decl(_out)

class nr_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(nr_scoreboard)

  uvm_analysis_imp_in  #(llr_item, nr_scoreboard)  in_imp;
  uvm_analysis_imp_out #(bits_item, nr_scoreboard) out_imp;

  llr_item q [$];
  int      word, frames, undecodable, words;
  int      snr, iters, gap;
  bit      early;
  int      used, exp_iters;         // of one frame, of all since reset

  covergroup cg;
    cp_snr:   coverpoint snr {bins low = {[0:300]}; bins fall = {[350:410]}; bins high = {[420:600]}; bins clean = {[800:1200]};}
    cp_iters: coverpoint iters {bins one = {1}; bins few = {[2:4]}; bins mid = {[5:12]}; bins many = {[13:63]};}
    cp_gap:   coverpoint gap {bins none = {0}; bins some = {[1:20]}; bins slow = {[50:90]};}
    cp_early: coverpoint early;
    cp_used:  coverpoint used iff (early) {bins least = {3}; bins some = {[4:9]}; bins more = {[10:63]};}
    cp_fail:  coverpoint (undecodable > 0);
  endgroup

  // The same bins as text, so that sim.py can add up all runs of a regression
  bit hit [string];
  function void note(string point, int v, int lo [], int hi []);
    foreach (lo[i]) if (v >= lo[i] && v <= hi[i]) hit[$sformatf("%s[%0d]", point, i)] = 1'b1;
  endfunction

  function void note_all();
    note("snr", snr, '{0, 350, 420, 800}, '{300, 410, 600, 1200});
    note("iters", iters, '{1, 2, 5, 13}, '{1, 4, 12, 63});
    note("gap", gap, '{0, 1, 50}, '{0, 20, 90});
    note("early", int'(early), '{0, 1}, '{0, 1});
    if (early) note("used", used, '{3, 4, 10}, '{3, 9, 63});
    note("fail", int'(undecodable > 0), '{0, 1}, '{0, 1});
  endfunction

  function new(string name, uvm_component parent);
    super.new(name, parent);
    in_imp  = new("in_imp", this);
    out_imp = new("out_imp", this);
    cg      = new();
  endfunction

  function void write_in(llr_item t);
    llr_item c = new();
    c.expected  = t.expected;
    c.errors    = t.errors;
    c.ebn0_x100 = t.ebn0_x100;
    c.iters     = t.iters;
    c.early     = t.early;
    c.gap_pct   = t.gap_pct;
    c.used      = t.used;
    exp_iters  += t.used;
    q.push_back(c);
  endfunction

  function void write_out(bits_item t);
    if (q.size() == 0) begin
      `uvm_error("SB", "output without a frame")
      return;
    end
    words++;
    if (t.data !== q[0].expected[word][P-1:0])
      `uvm_error("SB", $sformatf("frame %0d word %0d: got %h expected %h", frames, word, t.data, q[0].expected[word][P-1:0]))
    if (++word == 22 * W) begin
      llr_item f = q.pop_front();
      word = 0;
      frames++;
      undecodable += f.errors > 0;
      snr = f.ebn0_x100; iters = f.iters; early = f.early; gap = f.gap_pct; used = f.used;
      cg.sample();
      note_all();
    end
  endfunction

  function void flush();
    q.delete();
    word = 0;
    exp_iters = 0;
  endfunction

  function void check_phase(uvm_phase phase);
    if (q.size() != 0 || word != 0) `uvm_error("SB", $sformatf("%0d frames never came out", q.size()))
    if (frames == 0) `uvm_error("SB", "nothing was checked")
  endfunction

  function void report_phase(uvm_phase phase);
    string list;
    foreach (hit[b]) list = {list, " ", b};
    `uvm_info("COVER", list, UVM_NONE)
    `uvm_info("SB", $sformatf("%0d frames, %0d words compared, %0d frames undecodable, %0d iterations since reset, coverage %.0f%%",
              frames, words, undecodable, exp_iters, cg.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
