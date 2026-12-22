// Software twin of the on-chip test system: same random generators, encoder,
// noise tables and signature, so a run on the board can be repeated bit by bit.
#pragma once
#include <cmath>
#include <memory>
#include <new>
#include "fast_model.hpp"

struct Xs128 {
  uint32_t x, y, z, w;
  static uint32_t mix(uint32_t v) {
    v = (v ^ (v >> 16)) * 0x85ebca6bu;
    v = (v ^ (v >> 13)) * 0xc2b2ae35u;
    return v ^ (v >> 16);
  }
  void seed(uint32_t s, int id) {
    x = s ^ mix(4 * id + 1);
    y = mix(4 * id + 2);
    z = mix(4 * id + 3);
    w = mix(4 * id + 4) | 1;
  }
  uint32_t next() {
    uint32_t out = w, t = x ^ (x << 11);
    x = y; y = z; z = w;
    w = w ^ (w >> 19) ^ t ^ (t >> 8);
    return out;
  }
};

constexpr double CODE_RATE = double(K) / ((COLS - 2) * Z);

// Probability of each quantised channel value for a 0 bit, BPSK on AWGN.
inline void channel_pmf(double ebn0_db, const Quant &q, double p[16]) {
  double sigma = std::sqrt(1 / (2 * CODE_RATE * std::pow(10, ebn0_db / 10)));
  auto cdf = [&](double y) { return 0.5 * std::erfc(-(y - 1) / sigma / std::sqrt(2.0)); };
  for (int s = 0; s < 16; s++) {
    int v = s - 8;
    double lo = v <= -q.clip ? 0 : cdf(v / q.gain), hi = v >= q.clip - 1 ? 1 : cdf((v + 1) / q.gain);
    p[s] = v < -q.clip || v > q.clip - 1 ? 0 : hi - lo;
  }
}

// Alias table: {threshold[15:0], alias[3:0]}
inline void alias_table(const double p[16], uint32_t tbl[16]) {
  double r[16];
  int small[16], large[16], ns = 0, nl = 0;
  for (int i = 0; i < 16; i++) {
    r[i] = p[i] * 16;
    tbl[i] = 0xffffu << 4 | i;
    (r[i] < 1 ? small[ns++] : large[nl++]) = i;
  }
  while (ns && nl) {
    int s = small[--ns], l = large[--nl];
    tbl[s] = uint32_t(std::min(65535.0, std::floor(r[s] * 65536 + 0.5))) << 4 | l;
    r[l] -= 1 - r[s];
    (r[l] < 1 ? small[ns++] : large[nl++]) = l;
  }
}

class ChipModel {
 public:
  struct Stats {
    uint64_t frames = 0, frame_err = 0, bit_err = 0, raw_err = 0, sig = 0, iters = 0;
  };

  ChipModel(const Graph &g, const Quant &q, int lanes, uint32_t seed, const uint32_t tbl[16])
      : g_(g), p_(lanes), dec_(new (std::align_val_t(32)) FastDecoder(g, q)) {
    std::memcpy(tbl_, tbl, sizeof(tbl_));
    ng_ = (lanes * 20 + 31) / 32;
    for (int i = 0; i < ng_; i++) noise_[i].seed(seed, i);
    info_rng_[0].seed(seed, 1000);
    info_rng_[1].seed(seed, 1001);
    // Transmission order: shift of each column relative to the row that uses it first
    const int order[4] = {1, 0, 2, 3};
    int g0[ROWS];
    for (int r = 0; r < ROWS; r++) for (auto &e : g[r]) if (e.col == 0) g0[r] = e.shift;
    for (int c = 2; c < COLS; c++) {
      shift_[c] = -1;
      for (int r : order)
        for (auto &e : g[r]) if (e.col == c && shift_[c] < 0) shift_[c] = (e.shift - g0[r] + Z) % Z;
      if (c == 26) for (auto &e : g[4]) if (e.col == c) shift_[c] = (e.shift - g0[4] + Z) % Z;
    }
  }
  ~ChipModel() { operator delete(dec_, std::align_val_t(32)); }

  // Next frame of the on-chip source. Fills info() and channel().
  void generate() {
    const int w = Z / p_;
    for (int i = 0; i < KB * w; i++) {
      uint64_t v = info_rng_[0].next();
      v |= uint64_t(info_rng_[1].next()) << 32;
      for (int j = 0; j < p_; j++) info_[i * p_ + j] = v >> j & 1;
    }
    encode(g_, info_, cw_);
    std::memset(ch_, 0, sizeof(ch_));
    for (int c = 2; c < COLS; c++)
      for (int i = 0; i < w; i++) {
        uint32_t r[41];
        for (int k = 0; k < ng_; k++) r[k] = noise_[k].next();
        r[ng_] = 0;
        for (int j = 0; j < p_; j++) {
          int b = 20 * j;
          uint32_t u = uint32_t((uint64_t(r[b / 32 + 1]) << 32 | r[b / 32]) >> (b % 32)) & 0xfffff;
          uint32_t e = tbl_[u & 15];
          int v = int((u >> 4) < (e >> 4) ? u & 15 : e & 15) - 8;
          int x = c * Z + (i * p_ + j + shift_[c]) % Z;
          st_.raw_err += v < 0;
          ch_[x] = cw_[x] ? ~v : v;
        }
      }
  }

  void decode(int iters, bool stop = false) {
    for (int c = 0; c < COLS; c++) std::memcpy(dec_->channel(c), ch_ + c * Z, Z);
    st_.iters += dec_->decode(iters, stop);
    int e = 0;
    for (int c = 0; c < KB; c++) {
      const int8_t *l = dec_->app(c);
      for (int i = 0; i < Z; i += p_) {
        uint64_t v = 0;
        for (int j = 0; j < p_; j++) {
          uint64_t b = l[i + j] < 0;
          v |= b << j;
          e += b != info_[c * Z + i + j];
        }
        st_.sig ^= st_.sig << 7;
        st_.sig ^= st_.sig >> 9;
        st_.sig ^= v;
      }
    }
    st_.frames++;
    st_.bit_err += e;
    st_.frame_err += e > 0;
  }

  const uint8_t *info() const { return info_; }
  const uint8_t *codeword() const { return cw_; }
  const int8_t *channel() const { return ch_; }
  FastDecoder &decoder() { return *dec_; }
  const Stats &stats() const { return st_; }

 private:
  Graph g_;
  int p_, ng_;
  FastDecoder *dec_;
  uint32_t tbl_[16];
  Xs128 noise_[40], info_rng_[2];
  int shift_[COLS];
  uint8_t info_[K], cw_[N];
  int8_t ch_[N];
  Stats st_;
};
