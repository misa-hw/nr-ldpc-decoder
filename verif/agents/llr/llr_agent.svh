class llr_agent extends uvm_agent;
  `uvm_component_utils(llr_agent)

  llr_driver drv;
  uvm_sequencer #(llr_item) sqr;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    drv = llr_driver::type_id::create("drv", this);
    sqr = uvm_sequencer#(llr_item)::type_id::create("sqr", this);
    if (!uvm_config_db#(virtual llr_if)::get(this, "", "vif", drv.vif)) `uvm_fatal("CFG", "no llr_if")
  endfunction

  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
