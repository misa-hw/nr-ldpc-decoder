// C interface for the host tool.
#include <atomic>
#include <chrono>
#include <thread>
#include "chip_model.hpp"

static Graph graph;

extern "C" {

int nr_init(const char *path) {
  try { graph = load_graph(path); } catch (...) { return -1; }
  return 0;
}

void nr_table(double ebn0_db, uint32_t *tbl) {
  double p[16];
  channel_pmf(ebn0_db, Quant(), p);
  alias_table(p, tbl);
}

// Repeats a run of the board. out: frames, frame errors, bit errors, channel errors,
// signature, iterations
void nr_run(int lanes, uint32_t seed, int iters, int early, const uint32_t *tbl, uint64_t frames, uint64_t *out) {
  ChipModel m(graph, Quant(), lanes, seed, tbl);
  for (uint64_t f = 0; f < frames; f++) {
    m.generate();
    m.decode(iters, early);
  }
  auto &s = m.stats();
  out[0] = s.frames; out[1] = s.frame_err; out[2] = s.bit_err; out[3] = s.raw_err; out[4] = s.sig; out[5] = s.iters;
}

// Decoding speed of this computer in frames per second, data generation not counted.
double nr_cpu_speed(int iters, int early, int threads, double seconds) {
  uint32_t tbl[16];
  nr_table(4.2, tbl);
  std::atomic<uint64_t> total{0};
  std::atomic<bool> go{false}, stop{false};
  std::atomic<int> ready{0};
  std::vector<std::thread> th;
  for (int t = 0; t < threads; t++)
    th.emplace_back([&, t] {
      ChipModel m(graph, Quant(), 48, 1000 + t, tbl);
      std::vector<std::vector<int8_t>> pool(32);
      for (auto &p : pool) { m.generate(); p.assign(m.channel(), m.channel() + N); }
      ready++;
      while (!go) std::this_thread::yield();
      uint64_t n = 0;
      while (!stop) {
        auto &p = pool[n++ % pool.size()];
        for (int c = 0; c < COLS; c++) std::memcpy(m.decoder().channel(c), &p[c * Z], Z);
        m.decoder().decode(iters, early);
      }
      total += n;
    });
  while (ready < threads) std::this_thread::yield();
  auto t0 = std::chrono::steady_clock::now();
  go = true;
  std::this_thread::sleep_for(std::chrono::duration<double>(seconds));
  stop = true;
  double dt = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
  for (auto &x : th) x.join();
  return total / dt;
}
}
