// Fast regression bench: runs bench_core and compares every counter and the
// signature with the software twin. Every case is run four times without a reset in
// between, each with another seed: twice to the end, once without a frame limit until
// it is stopped, and once started in the middle of another run.  args: ebn0 iters frames seed pause early
#include <cstdio>
#include <cstdlib>
#include "Vbench_core.h"
#include "chip_model.hpp"
#include "verilated.h"

static Vbench_core *d;
static uint64_t t;
static uint32_t hot_every;             // hold the source from time to time, as the governor does
// The gated clock behaves like a BUFGCE: an edge passes if enable was high before it
static void clk() {
  d->hot_i = hot_every && (t / hot_every) % 3 == 1;
  d->clk_i = 0; d->clk_dp_i = 0; d->eval();
  bool ce = d->dp_ce_o;
  d->clk_i = 1; d->clk_dp_i = ce; d->eval(); t++;
}
static void wr(int a, uint32_t v) { d->wr_i = 1; d->addr_i = a; d->wdata_i = v; clk(); d->wr_i = 0; for (int i = 0; i < 4; i++) clk(); }
static uint32_t rd(int a) { d->rd_i = 1; d->addr_i = a; clk(); d->rd_i = 0; for (int i = 0; i < 6; i++) clk(); return d->rdata_o; }
static uint64_t rd64(int a) { uint64_t l = rd(a); return l | uint64_t(rd(a + 1)) << 32; }

int main(int argc, char **argv) {
  double ebn0 = argc > 1 ? atof(argv[1]) : 4.0;
  int iters = argc > 2 ? atoi(argv[2]) : 10, frames = argc > 3 ? atoi(argv[3]) : 20;
  uint32_t seed = argc > 4 ? strtoul(argv[4], 0, 0) : 1;
  hot_every = argc > 5 ? atoi(argv[5]) : 0;
  bool early = argc > 6 && atoi(argv[6]);
  d = new Vbench_core;
  d->rst_n_i = 0; d->wr_i = d->rd_i = d->gate_i = 0;
  for (int i = 0; i < 40; i++) clk();
  d->rst_n_i = 1;
  for (int i = 0; i < 10; i++) clk();
  int lanes = rd(1) & 255;

  Quant q;
  double p[16];
  uint32_t tbl[16];
  channel_pmf(ebn0, q, p);
  alias_table(p, tbl);
  for (int i = 0; i < 16; i++) wr(0x40 + i, tbl[i]);
  bool all = true;
  for (int run = 0; run < 4; run++, seed += 1000) {
    if (run == 3) {
      wr(4, seed + 1); wr(5, 0); wr(2, 1);
      for (int i = 0; i < 20011; i++) clk();
    }
    bool endless = run == 2;
    wr(3, iters | early << 8); wr(4, seed); wr(5, endless ? 0 : frames); wr(2, 1);
    uint64_t t0 = t, limit = t + 20000 + 8 * uint64_t(frames) * (1200 + iters * 48);   // 1/8 clock rate at worst
    if (hot_every) limit += (limit - t) * 2 + 100 * hot_every;
    if (endless) {
      for (int i = 0; i < 30000; i++) clk();
      wr(2, 2);
    }
    while (d->busy_o && t < limit) clk();
    bool hung = d->busy_o;
    wr(6, 0);

    uint32_t n = endless ? rd(0x10) : frames;
    ChipModel m(load_graph("model/bg1_z384.txt"), q, lanes, seed, tbl);
    for (uint32_t f = 0; f < n; f++) { m.generate(); m.decode(iters, early); }
    auto &s = m.stats();
    uint64_t fr = rd(0x10), fe = rd(0x11), be = rd64(0x12), raw = rd64(0x14), cyc = rd64(0x16), wait = rd64(0x1b), sig = rd64(0x18), its = rd64(0x1d);
    bool ok = !hung && fr == s.frames && fe == s.frame_err && be == s.bit_err && raw == s.raw_err && sig == s.sig && its == s.iters && fr > 0 && (endless || (wait > 0) == (hot_every > 0));
    printf("%s P=%d ebn0=%.2f iters=%d seed=%u frames %lu/%lu ferr %lu/%lu berr %lu/%lu raw %lu/%lu sig %016lx/%016lx cycles %lu (%.1f per frame), paused %lu, iterations %lu/%lu\n",
           ok ? "PASS" : "FAIL", lanes, ebn0, iters, seed, fr, s.frames, fe, s.frame_err, be, s.bit_err, raw, s.raw_err, sig, s.sig, cyc, double(cyc) / n, wait, its, s.iters);
    all &= ok;
    for (int i = 0; i < 500 * run; i++) clk();
  }
  return !all;
}
