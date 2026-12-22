class dec_base_test extends uvm_test;
  `uvm_component_utils(dec_base_test)
  nr_env         env;
  virtual llr_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    string path;
    env = nr_env::type_id::create("env", this);
    if (!uvm_config_db#(virtual llr_if)::get(this, "", "vif", vif)) `uvm_fatal("CFG", "no llr_if")
    if (!$value$plusargs("GRAPH=%s", path)) `uvm_fatal("CFG", "+GRAPH missing")
    if (nr_dpi_open(path, P) != 0) `uvm_fatal("DPI", {"cannot open ", path})
  endfunction

  task reset(int iters, bit early = 1'b0);
    vif.rst_n <= 1'b0;
    vif.iters <= 6'(iters);
    vif.early <= early;
    repeat (50) @(posedge vif.clk);
    env.sb.flush();
    vif.rst_n <= 1'b1;
    repeat (10) @(posedge vif.clk);
  endtask

  task drain();
    int guard = 0;
    while (env.sb.q.size() != 0 && guard < 60_000) begin
      @(posedge vif.clk);
      guard++;
    end
    repeat (50) @(posedge vif.clk);
    if (vif.iter_cnt != env.sb.exp_iters)
      `uvm_error("ITER", $sformatf("%0d iterations, the reference needed %0d", vif.iter_cnt, env.sb.exp_iters))
  endtask

  task frames(int n, int iters, bit b2b);
    frame_seq s = frame_seq::type_id::create("s");
    s.n = n;
    s.iters = iters;
    s.back_to_back = b2b;
    s.early = vif.early;
    s.start(env.llr.sqr);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    if (rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL) == 0) `uvm_info("TEST", "TEST PASSED", UVM_NONE)
    else `uvm_info("TEST", "TEST FAILED", UVM_NONE)
  endfunction
endclass

// Few frames, default settings
class dec_smoke_test extends dec_base_test;
  `uvm_component_utils(dec_smoke_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    reset(10);
    frames(6, 10, 1'b0);
    drain();
    phase.drop_objection(this);
  endtask
endclass

// Full pipeline, all buffers full
class dec_stream_test extends dec_base_test;
  `uvm_component_utils(dec_stream_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    reset(10);
    frames(24, 10, 1'b1);
    drain();
    phase.drop_objection(this);
  endtask
endclass

// Early stop: frames need different numbers of iterations and finish out of order
class dec_early_test extends dec_base_test;
  `uvm_component_utils(dec_early_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    reset(16, 1'b1);
    frames(20, 16, 1'b1);
    drain();
    phase.drop_objection(this);
  endtask
endclass

// Every iteration count class, random gaps
class dec_iters_test extends dec_base_test;
  `uvm_component_utils(dec_iters_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_phase(uvm_phase phase);
    int its [6];
    phase.raise_objection(this);
    its = '{1, 2, 4, $urandom_range(5, 12), $urandom_range(13, 24), 63};
    foreach (its[i]) begin
      reset(its[i]);
      frames(3, its[i], 1'b0);
      drain();
    end
    phase.drop_objection(this);
  endtask
endclass

// Reset at a random moment while frames are in flight, then decode normally
class dec_reset_test extends dec_base_test;
  `uvm_component_utils(dec_reset_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    repeat (3) begin
      reset(10);
      frames($urandom_range(2, 7), 10, 1'b1);
      repeat ($urandom_range(0, 1500)) @(posedge vif.clk);
      reset($urandom_range(6, 12));
      frames(3, int'(vif.iters), 1'b0);
      drain();
    end
    phase.drop_objection(this);
  endtask
endclass
