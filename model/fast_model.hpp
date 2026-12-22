// AVX2 version of the same decoder, 32 checks at a time. Used for the CPU
// comparison, error-rate curves and long runs; checked against RefDecoder.
#pragma once
#include <immintrin.h>
#include "nr_model.hpp"

class FastDecoder {
 public:
  FastDecoder(const Graph &g, const Quant &q) : q_(q) {
    for (int r = 0; r < ROWS; r++) {
      deg_[r] = g[r].size();
      for (int a = 0; a < deg_[r]; a++) e_[r][a] = g[r][a];
    }
    alignas(16) int8_t lv[16];
    for (int m = 0; m < 16; m++) lv[m] = (m >= q.thr[0]) + (m >= q.thr[1]) + (m >= q.thr[2]);
    level_ = _mm256_broadcastsi128_si256(_mm_load_si128((const __m128i *)lv));
    hi_ = _mm256_set1_epi8((1 << (q.lb - 1)) - 1);
    lo_ = _mm256_set1_epi8(-(1 << (q.lb - 1)));
  }
  // Channel values are written here, column by column, then decode().
  int8_t *channel(int col) { return l_[col]; }

  int decode(int iters, bool stop = false) {
    for (int c = 0; c < COLS; c++) std::memcpy(l_[c] + Z, l_[c], Z);
    std::memset(r_, 0, sizeof(r_));
    int it = 0;
    bool changed = true;
    flip_ = _mm256_set1_epi8(-1);
    for (bool last = false; !last; it++) {
      last = it == iters - 1 || (stop && it > 1 && !changed);
      alignas(16) int8_t mg[16] = {};
      for (int k = 0; k < 4; k++) mg[k] = q_.mag[q_.phase(it, iters, last)][k];
      mag_ = _mm256_broadcastsi128_si256(_mm_load_si128((const __m128i *)mg));
      std::memcpy(old0_, l_[0], 2 * Z);
      row<4>();
      row<1>();
      row<0>();
      row<2>();
      changed = _mm256_movemask_epi8(flip_);
      flip_ = _mm256_setzero_si256();
      row<3>();
    }
    return it;
  }
  bool bit(int col, int i) const { return l_[col][i] < 0; }
  const int8_t *app(int col) const { return l_[col]; }

 private:
  using V = __m256i;
  static V ld(const int8_t *p) { return _mm256_loadu_si256((const V *)p); }
  static void st(int8_t *p, V v) { _mm256_storeu_si256((V *)p, v); }

  template <int R> void row() {
    constexpr int d = R == 4 ? 3 : 19;
    const V z = _mm256_setzero_si256(), one = _mm256_set1_epi8(1), m15 = _mm256_set1_epi8(15);
    for (int w = 0; w < Z; w += 32) {
      V q[d], lv[d], old[d], m1 = _mm256_set1_epi8(3), m2 = m1, s = z;
#pragma GCC unroll 19
      for (int a = 0; a < d; a++) {
        const int8_t *src = R == 1 && a == 0 ? old0_ : l_[e_[R][a].col];
        old[a] = ld(src + e_[R][a].shift + w);
        V x = _mm256_sub_epi8(old[a], ld(r_[R][a] + w));
        V mag = _mm256_min_epu8(_mm256_xor_si256(x, _mm256_cmpgt_epi8(z, x)), m15);
        V l = _mm256_shuffle_epi8(level_, mag);
        q[a] = x;
        lv[a] = l;
        s = _mm256_xor_si256(s, x);
        m2 = _mm256_min_epu8(m2, _mm256_max_epu8(m1, l));
        m1 = _mm256_min_epu8(m1, l);
      }
      const V v1 = _mm256_shuffle_epi8(mag_, m1), v2 = _mm256_shuffle_epi8(mag_, m2);
#pragma GCC unroll 19
      for (int a = 0; a < d; a++) {
        V m = _mm256_blendv_epi8(v1, v2, _mm256_cmpeq_epi8(lv[a], m1));
        m = _mm256_sign_epi8(m, _mm256_or_si256(_mm256_xor_si256(s, q[a]), one));
        V y = _mm256_add_epi8(q[a], m);
        if (R == 4 && a == 0) y = _mm256_sub_epi8(m, ld(r_[4][0] + w));
        if (R == 1 && a == 0) y = _mm256_add_epi8(y, ld(delta_ + e_[1][0].shift + w));
        if (!(R == 4 && a != 1)) y = _mm256_max_epi8(lo_, _mm256_min_epi8(hi_, y));
        st(out_[a] + w, y);
        if (e_[R][a].col < KB && !(R == 4 && a == 0)) flip_ = _mm256_or_si256(flip_, _mm256_xor_si256(old[a], y));
        if (!(R == 4 && a == 2)) st(r_[R][a] + w, m);
      }
    }
    for (int a = 0; a < d; a++) {
      if (R == 4 && a == 2) continue;
      int8_t *dst = R == 4 && a == 0 ? delta_ : l_[e_[R][a].col];
      int s = e_[R][a].shift;
      std::memcpy(dst + s, out_[a], Z - s);
      std::memcpy(dst, out_[a] + Z - s, s);
      std::memcpy(dst + Z, dst, Z);
    }
  }

  Quant q_;
  int deg_[ROWS];
  Edge e_[ROWS][19];
  V level_, mag_, hi_, lo_, flip_;
  alignas(32) int8_t l_[COLS][2 * Z];
  alignas(32) int8_t r_[ROWS][19][Z];
  alignas(32) int8_t old0_[2 * Z], delta_[2 * Z], out_[19][Z];
};
