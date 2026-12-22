// Error rate of the decoder most published designs use: layered offset min-sum,
// 8-bit values, 6-bit messages. Baseline for the loss caused by 3-bit messages.
// conventional EBN0 ITERS FRAME_ERRORS MAX_FRAMES [GAIN] [SEED]
#include <cmath>
#include <cstdio>
#include <immintrin.h>
#include <memory>
#include "chip_model.hpp"

using V = __m256i;

struct Conventional {
  explicit Conventional(const Graph &g) : g_(g) {}
  alignas(32) int8_t l[COLS][Z];

  void decode(int iters) {
    std::memset(r_, 0, sizeof r_);
    for (int it = 0; it < iters; it++)
      for (int r = 0; r < ROWS; r++) row(r);
  }

 private:
  void row(int r) {
    const int d = g_[r].size();
    const V z = _mm256_setzero_si256(), one = _mm256_set1_epi8(1), m31 = _mm256_set1_epi8(31);
    for (int a = 0; a < d; a++) {
      const auto [c, s] = g_[r][a];
      std::memcpy(t_[a], l[c] + s, Z - s);
      std::memcpy(t_[a] + Z - s, l[c], s);
    }
    for (int w = 0; w < Z; w += 32) {
      V q[19], mg[19], m1 = m31, m2 = m31, sg = z;
      for (int a = 0; a < d; a++) {
        q[a] = _mm256_subs_epi8(_mm256_load_si256((V *)(t_[a] + w)), _mm256_load_si256((V *)(r_[r][a] + w)));
        mg[a] = _mm256_min_epu8(_mm256_abs_epi8(q[a]), m31);
        sg = _mm256_xor_si256(sg, q[a]);
        m2 = _mm256_min_epu8(m2, _mm256_max_epu8(m1, mg[a]));
        m1 = _mm256_min_epu8(m1, mg[a]);
      }
      const V v1 = _mm256_subs_epu8(m1, one), v2 = _mm256_subs_epu8(m2, one);
      for (int a = 0; a < d; a++) {
        V m = _mm256_blendv_epi8(v1, v2, _mm256_cmpeq_epi8(mg[a], m1));
        m = _mm256_sign_epi8(m, _mm256_or_si256(_mm256_xor_si256(sg, q[a]), one));
        _mm256_store_si256((V *)(r_[r][a] + w), m);
        _mm256_store_si256((V *)(t_[a] + w), _mm256_adds_epi8(q[a], m));
      }
    }
    for (int a = 0; a < d; a++) {
      const auto [c, s] = g_[r][a];
      std::memcpy(l[c] + s, t_[a], Z - s);
      std::memcpy(l[c], t_[a] + Z - s, s);
    }
  }
  const Graph &g_;
  alignas(32) int8_t t_[19][Z];
  alignas(32) int8_t r_[ROWS][19][Z];
};

int main(int argc, char **argv) {
  if (argc < 5) return 1;
  const double ebn0 = atof(argv[1]), gain = argc > 5 ? atof(argv[5]) : 8;
  const int iters = atoi(argv[2]), max_err = atoi(argv[3]), max_frames = atoi(argv[4]);
  const int seed = argc > 6 ? atoi(argv[6]) : 1;
  Graph g = load_graph("model/bg1_z384.txt");

  std::vector<float> noise(65536);
  for (int i = 0; i < 65536; i++) {
    double p = (i + 0.5) / 65536, lo = -9, hi = 9;
    for (int k = 0; k < 50; k++) {
      double m = (lo + hi) / 2;
      (0.5 * erfc(-m / sqrt(2)) < p ? lo : hi) = m;
    }
    noise[i] = lo;
  }
  const double sigma = sqrt(1 / (2 * (22.0 / 25) * pow(10, ebn0 / 10)));
  std::vector<int8_t> tab(65536);
  for (int i = 0; i < 65536; i++)
    tab[i] = std::clamp((int)std::lround((1 + sigma * noise[i]) * gain), -31, 31);

  uint32_t tbl[16];
  double pm[16];
  channel_pmf(4, Quant(), pm);
  alias_table(pm, tbl);
  auto src = std::make_unique<ChipModel>(g, Quant(), 48, seed, tbl);
  std::vector<std::vector<uint8_t>> words(16);
  for (auto &w : words) { src->generate(); w.assign(src->codeword(), src->codeword() + N); }

  uint64_t s = 0x9e3779b97f4a7c15ull * (seed + 1), s1 = ~s;
  auto rnd = [&] {
    uint64_t a = s, b = s1;
    s = b; a ^= a << 23; s1 = a ^ b ^ (a >> 17) ^ (b >> 26);
    return s1 + b;
  };
  auto dec = std::make_unique<Conventional>(g);
  int frames = 0, fe = 0;
  uint64_t be = 0;
  while (fe < max_err && frames < max_frames) {
    auto &w = words[rnd() % 16];
    for (int c = 0; c < COLS; c++)
      for (int i = 0; i < Z; i += 4) {
        uint64_t r = rnd();
        for (int k = 0; k < 4; k++) {
          int v = c < 2 ? 0 : tab[r >> (16 * k) & 65535];
          dec->l[c][i + k] = w[c * Z + i + k] ? -v : v;
        }
      }
    dec->decode(iters);
    int b = 0;
    for (int c = 0; c < KB; c++)
      for (int i = 0; i < Z; i++) b += (dec->l[c][i] < 0) != w[c * Z + i];
    be += b;
    fe += b != 0;
    frames++;
  }
  printf("%.2f %d %d %d %.3e %.3e\n", ebn0, iters, frames, fe, double(fe) / frames, double(be) / frames / K);
}
