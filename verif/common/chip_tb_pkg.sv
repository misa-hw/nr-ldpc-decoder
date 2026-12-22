// System test: drives the chip through its serial port and compares every counter and
// the signature with the software twin the host tool uses.
package chip_tb_pkg;
  timeunit 1ns; timeprecision 1ps;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  import "DPI-C" function int  nr_init(input string path);
  import "DPI-C" function void nr_table(input real ebn0_db, output int unsigned tbl[16]);
  import "DPI-C" function void nr_run(input int lanes, input int unsigned seed, input int iters, input int early,
    input int unsigned tbl[16], input longint unsigned frames, output longint unsigned o[6]);

  localparam int unsigned T85 = 46573;

  class chip_system_test extends uvm_test;
    `uvm_component_utils(chip_system_test)
    virtual uart_if  uart;
    virtual probe_if probe;
    int lanes, checks;

    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
      string path;
      if (!uvm_config_db#(virtual uart_if)::get(this, "", "uart", uart) ||
          !uvm_config_db#(virtual probe_if)::get(this, "", "probe", probe)) `uvm_fatal("CFG", "no interface")
      if (!$value$plusargs("GRAPH=%s", path) || nr_init(path) != 0) `uvm_fatal("CFG", "no base graph")
    endfunction

    task wr(byte unsigned a, int unsigned v);
      byte unsigned b;
      bit ok;
      uart.send("W"); uart.send(a);
      for (int i = 3; i >= 0; i--) uart.send(v[8*i +: 8]);
      uart.get(b, ok);
      if (!ok || b != "K") `uvm_error("UART", $sformatf("write %02h not acknowledged", a))
    endtask

    task rd(byte unsigned a, output int unsigned v);
      byte unsigned b;
      bit ok;
      uart.send("R"); uart.send(a);
      for (int i = 3; i >= 0; i--) begin
        uart.get(b, ok);
        if (!ok) `uvm_fatal("UART", $sformatf("read %02h not answered", a))
        v[8*i +: 8] = b;
      end
    endtask

    task rd64(byte unsigned a, output longint unsigned v);
      int unsigned lo, hi;
      rd(a, lo); rd(a + 8'd1, hi);
      v = {hi, lo};
    endtask

    function void expect_eq(string what, longint unsigned got, longint unsigned want);
      checks++;
      if (got != want) `uvm_error("CHECK", $sformatf("%s: %0h, expected %0h", what, got, want))
    endfunction

    task start(real ebn0, int iters, int unsigned seed, int unsigned frames, bit early);
      int unsigned tbl[16];
      nr_table(ebn0, tbl);
      for (int i = 0; i < 16; i++) wr(8'(8'h40 + i), tbl[i]);
      wr(8'h03, {23'd0, early, 8'(iters)});
      wr(8'h04, seed);
      wr(8'h05, frames);
      wr(8'h02, 1);
    endtask

    task finish(real ebn0, int iters, int unsigned seed, int unsigned frames, bit early);
      int unsigned     v, tbl[16];
      longint unsigned l, m[6];
      for (int i = 0; i < 200; i++) begin
        rd(8'h02, v);
        if (!v[0]) break;
      end
      expect_eq("busy", v[0], 0);
      wr(8'h06, 0);
      nr_table(ebn0, tbl);
      nr_run(lanes, seed, iters, early, tbl, frames, m);
      rd(8'h10, v);   expect_eq("frames", v, m[0]);
      rd(8'h11, v);   expect_eq("frame errors", v, m[1]);
      rd64(8'h12, l); expect_eq("bit errors", l, m[2]);
      rd64(8'h14, l); expect_eq("channel errors", l, m[3]);
      rd64(8'h18, l); expect_eq("signature", l, m[4]);
      rd64(8'h1d, l); expect_eq("iterations", l, m[5]);
      `uvm_info("RUN", $sformatf("%0d frames at %0.1f dB, %0d wrong, signature %016h", m[0], ebn0, m[1], m[4]), UVM_LOW)
    endtask

    task run_phase(uvm_phase phase);
      int unsigned v, limit, edges;
      longint unsigned c0, c1;
      phase.raise_objection(this);
      #1us expect_eq("hot before the first temperature", probe.hot, 1);
      #300us expect_eq("hot with a normal temperature", probe.hot, 0);
      rd(8'h00, v); expect_eq("id", v, 32'h4E524C44);
      rd(8'h01, v); lanes = v[7:0]; expect_eq("lanes", lanes, `LANES);
      rd(8'h80, v); expect_eq("temperature 45 C", v > 41240 && v < 41500, 1);
      rd(8'h81, v); expect_eq("0.97 V", v > 21100 && v < 21280, 1);
      expect_eq("clock of the idle data path", probe.edges, 0);

      wr(8'h03, 0);  rd(8'h03, v); expect_eq("0 iterations become 1", v, 1);
      start(3.9, 10, 5, 30, 0);
      finish(3.9, 10, 5, 30, 0);
      expect_eq("full clock rate reached", probe.most, 64);
      rd64(8'h1b, c0); expect_eq("pause without a reason", c0, 0);

      // A limit below the present temperature stops the clock, but loses nothing
      start(3.8, 8, 6, 120, 1);
      wr(8'h82, 40000);
      #50us;
      rd(8'h02, v); expect_eq("paused and busy", v[1:0], 3);
      rd(8'h82, limit); expect_eq("hot flag", limit[16], 1);
      edges = probe.edges;
      #20us expect_eq("clock while paused", probe.edges, edges);
      wr(8'h06, 0); rd64(8'h16, c0); rd64(8'h1b, c1);
      wr(8'h06, 0); rd64(8'h16, c1); expect_eq("cycle counter while paused", c1, c0);
      wr(8'h82, 60000);
      rd(8'h82, limit); expect_eq("limit stays at 85 C", limit[15:0], T85);
      finish(3.8, 8, 6, 120, 1);
      rd64(8'h1b, c0); expect_eq("pause counted", c0 > 0, 1);

      // A dead sensor counts as hot, and so does a hot chip
      probe.sensor_off = 1'b1;
      #1500us expect_eq("hot without a sensor", probe.hot, 1);
      probe.sensor_off = 1'b0;
      #200us expect_eq("sensor back", probe.hot, 0);
      if ($realtime < 14ms) #(14ms - $realtime);
      #300us expect_eq("hot at 90 C", probe.hot, 1);
      phase.drop_objection(this);
    endtask

    function void report_phase(uvm_phase phase);
      uvm_report_server s = uvm_report_server::get_server();
      int bad = s.get_severity_count(UVM_ERROR) + s.get_severity_count(UVM_FATAL);
      `uvm_info("TEST", $sformatf("%0d checks, %s", checks, bad == 0 && checks > 25 ? "TEST PASSED" : "TEST FAILED"), UVM_NONE)
    endfunction
  endclass
endpackage
