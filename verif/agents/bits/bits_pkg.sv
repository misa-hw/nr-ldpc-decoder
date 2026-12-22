package bits_pkg;
  import uvm_pkg::*;
  import nr_pkg::*;
  `include "uvm_macros.svh"

  class bits_item extends uvm_sequence_item;
    `uvm_object_utils(bits_item)
    bit [P-1:0] data;
    function new(string name = "bits_item");
      super.new(name);
    endfunction
  endclass

  class bits_monitor extends uvm_monitor;
    `uvm_component_utils(bits_monitor)
    virtual bits_if vif;
    uvm_analysis_port #(bits_item) ap;

    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual bits_if)::get(this, "", "vif", vif)) `uvm_fatal("CFG", "no bits_if")
    endfunction

    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if (vif.valid === 1'b1) begin
          bits_item it = bits_item::type_id::create("it");
          if ($isunknown(vif.data)) `uvm_error("X", "unknown bits on the decoder output")
          it.data = vif.data;
          ap.write(it);
        end
      end
    endtask
  endclass
endpackage
