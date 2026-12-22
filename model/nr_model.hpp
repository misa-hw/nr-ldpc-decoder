// Bit-exact reference of the decoder arithmetic. Written from the algorithm,
// check by check, without any of the RTL's word order or pipeline. The row order and
// the early stop rule are part of the algorithm and the same in both. Rows 1 and 4 are
// updated in one step, so the schedule is layered except for column 0 in these two.
#pragma once
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

constexpr int Z = 384, KB = 22, ROWS = 5, COLS = 27, K = KB * Z, N = COLS * Z;

struct Edge { int col, shift; };
using Graph = std::array<std::vector<Edge>, ROWS>;

inline Graph load_graph(const std::string &path) {
  Graph g;
  std::ifstream f(path);
  if (!f) throw std::runtime_error("cannot open " + path);
  std::string line;
  while (std::getline(f, line)) {
    if (line.empty() || line[0] == '#') continue;
    std::istringstream s(line);
    int r, c, v;
    s >> r >> c >> v;
    g.at(r).push_back({c, v % Z});
  }
  return g;
}

// Values are integers x that stand for x + 0.5, so the sign bit alone gives the
// hard decision and negation is a bitwise NOT.
struct Quant {
  int lb = 5;                     // bits of the a-posteriori value
  int clip = 8;                   // channel values lie in [-clip, clip-1]
  double gain = 9.09;             // channel value = floor(y * gain)
  int thr[3] = {1, 2, 4};         // magnitude levels
  int mag[4][4] = {{0, 1, 3, 6}, {0, 1, 2, 4}, {0, 1, 2, 5}, {1, 2, 3, 6}};
  int late = 4;                   // the last `late` iterations use stronger messages
  int phase(int it, int iters, bool last = false) const {
    if (last || it == iters - 1) return 3;
    if (it == 0) return 0;
    return it >= iters - late ? 2 : 1;
  }
};

class RefDecoder {
 public:
  RefDecoder(const Graph &g, const Quant &q) : g_(g), q_(q) {}

  // ch: N channel values, columns 0 and 1 are punctured and must be 0.
  // hard: K decided bits after `iters` iterations. With early stop, an iteration is
  // the last one if no information bit changed sign in the four rows before the
  // last row of the previous iteration. Returns the number of iterations used.
  int decode(const int8_t *ch, int iters, bool stop, uint8_t *hard) {
    for (int i = 0; i < N; i++) l_[i] = ch[i];
    for (int r = 0; r < ROWS; r++) r_[r].assign(g_[r].size() * Z, 0);
    int it = 0;
    bool changed = true, tail = true;    // tail: from the previous iteration's last row
    for (bool last = false; !last; it++) {
      last = it == iters - 1 || (stop && it > 1 && !changed);
      ph_ = q_.phase(it, iters, last);
      flip_ = tail;
      rows_1_and_4();
      row(0);
      row(2);
      changed = flip_;
      flip_ = false;
      row(3);
      tail = flip_;
    }
    for (int i = 0; i < K; i++) hard[i] = l_[i] < 0;
    return it;
  }

 private:
  int sat(int v) const {
    int m = 1 << (q_.lb - 1);
    return std::max(-m, std::min(m - 1, v));
  }
  int level(int q) const {
    int a = q < 0 ? ~q : q;
    return (a >= q_.thr[0]) + (a >= q_.thr[1]) + (a >= q_.thr[2]);
  }
  // New messages of check i of row r, from the a-posteriori values in `l`.
  void check(int r, int i, const int *l, int *q, int *m) {
    const auto &e = g_[r];
    int d = e.size();
    for (int a = 0; a < d; a++) q[a] = l[e[a].col * Z + (i + e[a].shift) % Z] - r_[r][a * Z + i];
    for (int a = 0; a < d; a++) {
      int lo = 3, sgn = 0;
      for (int b = 0; b < d; b++)
        if (b != a) {
          lo = std::min(lo, level(q[b]));
          sgn ^= q[b] < 0;
        }
      m[a] = sgn ? -q_.mag[ph_][lo] : q_.mag[ph_][lo];
    }
  }
  void update(int col, int i, int v) {
    int &l = l_[col * Z + i];
    v = sat(v);
    if (col < KB && (v < 0) != (l < 0)) flip_ = true;
    l = v;
  }
  void row(int r) {
    int q[20], m[20];
    const auto &e = g_[r];
    for (int i = 0; i < Z; i++) {
      check(r, i, l_, q, m);
      for (size_t a = 0; a < e.size(); a++) {
        r_[r][a * Z + i] = m[a];
        update(e[a].col, (i + e[a].shift) % Z, q[a] + m[a]);
      }
    }
  }
  // Row 4 only touches columns 0 and 1 and its own parity bit, and row 1 does not
  // use column 1. Both rows start from the same column 0 and their updates add up.
  void rows_1_and_4() {
    static thread_local int old[N], delta[Z];
    std::memcpy(old, l_, sizeof(old));
    int q[20], m[20];
    for (int i = 0; i < Z; i++) {
      check(4, i, old, q, m);
      for (int a = 0; a < 3; a++) {
        int x = (i + g_[4][a].shift) % Z, c = g_[4][a].col;
        if (c == 0) delta[x] = m[a] - r_[4][a * Z + i];
        if (c == 1) update(c, x, q[a] + m[a]);
        // the parity column has degree 1: its input never changes
        r_[4][a * Z + i] = c == 26 ? 0 : m[a];
      }
    }
    const auto &e = g_[1];
    for (int i = 0; i < Z; i++) {
      check(1, i, old, q, m);
      for (size_t a = 0; a < e.size(); a++) {
        int x = (i + e[a].shift) % Z;
        r_[1][a * Z + i] = m[a];
        update(e[a].col, x, q[a] + m[a] + (e[a].col == 0 ? delta[x] : 0));
      }
    }
  }

  Graph g_;
  Quant q_;
  int ph_ = 0;
  bool flip_ = false;
  int l_[N];
  std::vector<int> r_[ROWS];
};

// Systematic encoder straight from the parity-check equations.
inline void encode(const Graph &g, const uint8_t *info, uint8_t *cw) {
  std::memset(cw, 0, N);
  std::memcpy(cw, info, K);
  auto shift = [&](int r, int c) {
    for (auto &e : g[r]) if (e.col == c) return e.shift;
    return -1;
  };
  static thread_local uint8_t s[4][Z];
  for (int r = 0; r < 4; r++)
    for (int i = 0; i < Z; i++) {
      s[r][i] = 0;
      for (auto &e : g[r]) if (e.col < KB) s[r][i] ^= info[e.col * Z + (i + e.shift) % Z];
    }
  // Columns 23 to 25 cancel in the sum of rows 0 to 3; column 22 has shifts 1, 0, 1
  // in rows 0, 1, 3, so what is left is column 22 itself.
  uint8_t *p = cw + K;
  if (shift(0, 22) != 1 || shift(1, 22) != 0 || shift(3, 22) != 1) throw std::runtime_error("unexpected core");
  for (int i = 0; i < Z; i++) p[i] = s[0][i] ^ s[1][i] ^ s[2][i] ^ s[3][i];
  for (int i = 0; i < Z; i++) p[Z + i] = s[0][i] ^ p[(i + 1) % Z];                // row 0
  for (int i = 0; i < Z; i++) p[2 * Z + i] = s[1][i] ^ p[i] ^ p[Z + i];           // row 1
  for (int i = 0; i < Z; i++) p[3 * Z + i] = s[2][i] ^ p[2 * Z + i];              // row 2
  for (int i = 0; i < Z; i++)
    cw[26 * Z + i] = info[(i + shift(4, 0)) % Z] ^ info[Z + (i + shift(4, 1)) % Z];  // row 4
}

inline bool parity_ok(const Graph &g, const uint8_t *cw) {
  for (int r = 0; r < ROWS; r++)
    for (int i = 0; i < Z; i++) {
      int s = 0;
      for (auto &e : g[r]) s ^= cw[e.col * Z + (i + e.shift) % Z];
      if (s) return false;
    }
  return true;
}
