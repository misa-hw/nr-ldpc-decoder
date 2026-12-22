class nr_env extends uvm_env;
  `uvm_component_utils(nr_env)

  llr_agent     llr;
  bits_monitor  bits;
  nr_scoreboard sb;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    llr  = llr_agent::type_id::create("llr", this);
    bits = bits_monitor::type_id::create("bits", this);
    sb   = nr_scoreboard::type_id::create("sb", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    llr.drv.ap.connect(sb.in_imp);
    bits.ap.connect(sb.out_imp);
  endfunction
endclass

class frame_seq extends uvm_sequence #(llr_item);
  `uvm_object_utils(frame_seq)
  int n = 6;
  int iters = 10;
  bit early = 1'b0;
  bit back_to_back = 1'b0;

  function new(string name = "frame_seq");
    super.new(name);
  endfunction

  task body();
    repeat (n) begin
      req = llr_item::type_id::create("req");
      start_item(req);
      if (!req.randomize() with {back_to_back -> (gap_pct == 0 && pause == 0);}) `uvm_fatal("SEQ", "randomize failed")
      req.iters = iters;
      req.early = early;
      finish_item(req);
    end
  endtask
endclass
