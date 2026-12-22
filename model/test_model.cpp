// RefDecoder and FastDecoder must agree on every bit, encoder output must satisfy
// all parity checks.
#include <cstdio>
#include "chip_model.hpp"
int main() {
  Graph g = load_graph("model/bg1_z384.txt");
  Quant q;
  int bad = 0, enc = 0, frames = 0, failed = 0;
  auto ref = std::make_unique<RefDecoder>(g, q);
  std::vector<uint8_t> h(K);
  const double snr[] = {0, 2, 3.5, 3.8, 3.9, 4.1};
  const int its[] = {1, 2, 5, 8, 10, 17};
  for (int s = 0; s < 6; s++)
    for (int n = 0; n < 6; n++) {
      double p[16];
      uint32_t t[16];
      channel_pmf(snr[s], q, p);
      alias_table(p, t);
      ChipModel m(g, q, s % 2 ? 64 : 48, 10 * s + n, t);
      for (int f = 0; f < 6; f++) {
        m.generate();
        enc += !parity_ok(g, m.codeword());
        const bool stop = f % 2;
        const uint64_t before = m.stats().iters;
        m.decode(its[n], stop);
        bad += ref->decode(m.channel(), its[n], stop, h.data()) != int(m.stats().iters - before);
        for (int i = 0; i < K; i++) bad += h[i] != m.decoder().bit(i / Z, i % Z);
        frames++;
      }
      failed += m.stats().frame_err;
    }
  printf("%s: %d frames (%d undecodable), %d bits differ, %d codewords violate parity\n",
         bad || enc ? "FAIL" : "PASS", frames, failed, bad, enc);
  return bad || enc;
}
