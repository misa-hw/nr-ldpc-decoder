class llr_driver extends uvm_driver #(llr_item);
  `uvm_component_utils(llr_driver)

  virtual llr_if vif;
  uvm_analysis_port #(llr_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    vif.valid <= 1'b0;
    forever begin
      seq_item_port.get_next_item(req);
      req.compute();
      repeat (req.pause) @(posedge vif.clk);
      do @(posedge vif.clk); while (!(vif.rst_n && vif.ready));
      ap.write(req);
      foreach (req.llr[i]) begin
        while ($urandom_range(99) < req.gap_pct) begin
          vif.valid <= 1'b0;
          vif.data  <= 'x;
          @(posedge vif.clk);
        end
        vif.valid <= 1'b1;
        vif.data  <= req.llr[i][P*MB-1:0];
        @(posedge vif.clk);
      end
      vif.valid <= 1'b0;
      vif.data  <= 'x;
      // ready is registered, let it see this frame
      repeat (4) @(posedge vif.clk);
      seq_item_port.item_done();
    end
  endtask

endclass
