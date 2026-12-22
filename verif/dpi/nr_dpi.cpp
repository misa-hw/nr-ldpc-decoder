// Stimulus and expected results for the UVM testbench. Uses its own noise and the
// scalar reference decoder, not the on-chip source or the AVX2 model.
#include <memory>
#include <random>
#include <vector>
#include <cmath>
#include "nr_model.hpp"
#include "svdpi.h"

namespace {
Graph graph;
std::unique_ptr<RefDecoder> ref;
std::vector<int8_t> ch(N);
std::vector<uint8_t> info(K), cw(N), hard(K);
int lanes, errors, used;
}

extern "C" {
int nr_dpi_open(const char *path, int p) {
  try { graph = load_graph(path); } catch (...) { return -1; }
  ref = std::make_unique<RefDecoder>(graph, Quant());
  lanes = p;
  return 0;
}

// One random frame at the given Eb/N0; returns the number of undecoded bits
int nr_dpi_frame(int seed, int ebn0_x100, int iters, int stop) {
  std::mt19937_64 r(seed);
  std::normal_distribution<double> gauss;
  Quant q;
  double sigma = std::sqrt(1 / (2 * 0.88 * std::pow(10, ebn0_x100 / 1000.0)));
  for (auto &b : info) b = r() & 1;
  encode(graph, info.data(), cw.data());
  if (!parity_ok(graph, cw.data())) return -1;
  for (int i = 0; i < N; i++) {
    int v = i < 2 * Z ? 0 : int(std::floor(((cw[i] ? -1 : 1) + sigma * gauss(r)) * q.gain));
    ch[i] = std::max(-q.clip, std::min(q.clip - 1, v));
  }
  used = ref->decode(ch.data(), iters, stop, hard.data());
  errors = 0;
  for (int i = 0; i < K; i++) errors += hard[i] != info[i];
  return errors;
}

// Iterations the reference decoder spent on the last frame
int nr_dpi_iters() { return used; }

// Input word: `lanes` values of column col, in the check order of its first row
void nr_dpi_llr(int col, int word, svBitVecVal *out) {
  static const int order[] = {1, 0, 2, 3};
  int row = 4;
  if (col != 26)
    for (int r : order) {
      bool has = false;
      for (auto &e : graph[r]) has |= e.col == col;
      if (has) { row = r; break; }
    }
  int s = 0, s0 = 0;
  for (auto &e : graph[row]) {
    if (e.col == col) s = e.shift;
    if (e.col == 0) s0 = e.shift;
  }
  for (int i = 0; i < 8; i++) out[i] = 0;
  for (int j = 0; j < lanes; j++) {
    int v = ch[col * Z + (word * lanes + j + s - s0 + Z) % Z] & 15;
    out[j / 8] |= uint32_t(v) << (4 * (j % 8));
  }
}

void nr_dpi_expect(int word, svBitVecVal *out) {
  out[0] = out[1] = 0;
  for (int j = 0; j < lanes; j++) out[j / 32] |= uint32_t(hard[word * lanes + j]) << (j % 32);
}
}
