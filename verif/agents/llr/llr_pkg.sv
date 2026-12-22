package llr_pkg;
  import uvm_pkg::*;
  import nr_pkg::*;
  `include "uvm_macros.svh"
  import "DPI-C" function int  nr_dpi_open(string path, int p);
  import "DPI-C" function int  nr_dpi_frame(int seed, int ebn0_x100, int iters, int stop);
  import "DPI-C" function int  nr_dpi_iters();
  import "DPI-C" function void nr_dpi_llr(int col, int word, output bit [255:0] v);
  import "DPI-C" function void nr_dpi_expect(int word, output bit [63:0] v);

  `include "llr_item.svh"
  `include "llr_driver.svh"
  `include "llr_agent.svh"
endpackage
