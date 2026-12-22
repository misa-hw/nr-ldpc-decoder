#!/usr/bin/env python3
"""5G NR LDPC decoder on the Wukong board.

  ldpc.py demo                      live demonstration, about 25 seconds
  ldpc.py info                      clock, size, temperature, core voltage
  ldpc.py speed  [--iters N]        throughput from the hardware cycle counter
  ldpc.py verify [--frames N]       bit-exact comparison with the software model
  ldpc.py soak   [--seconds N]      long run at one operating point
  ldpc.py curve  [--errors N]       error rate against noise, written to results/fer_board.csv
"""
import argparse
import os
import sys
import time
from concurrent.futures import ThreadPoolExecutor

from board import K, N_MOTHER, ROOT, Board, Model
from demo import demo  # noqa: F401


def info(b, _m, _a):
    t, v = b.sensors()
    print(f"built from commit {b.build}, {b.lanes} lanes, {b.frames_in_flight} frames interleaved, core clock {b.clock_hz / 1e6:.3f} MHz, "
          f"die {t:.1f} C, VCCINT {v:.3f} V, between %.3f and %.3f V since the last clear" % b.voltage_range())


def speed(b, m, a):
    f = b.clock_hz
    print(f"core clock {f / 1e6:.3f} MHz (measured against the 50 MHz crystal), built from commit {b.build}")
    for it in a.iters or [10, 8, 4]:
        b.cool_down(46)                       # so that it does not have to pause
        s = b.measure(m.table(a.ebn0), it, min(a.seconds, 1), early=a.early)
        if s["paused"]:
            print(f"    paused for {s['paused'] / f:.2f} s to stay below the temperature limit, not counted below")
        fps = s["frames"] * f / s["cycles"]
        t = b.sensors()[0]
        mean = s["iters"] / s["frames"]
        print(f"{it:3d} iterations{f' at most, {mean:.2f} on average' if a.early else ''}: {s['frames']} frames in {s['cycles']} clocks = {s['cycles'] / s['frames']:.2f} "
              f"per frame, {fps * K / 1e9:.3f} Gb/s information, {fps * N_MOTHER / 1e9:.3f} Gb/s coded, "
              f"{fps * N_MOTHER * mean / 1e9:.1f} Gb/s x iterations, FER {s['frame_err'] / s['frames']:.1e}, "
              f"{t:.0f} C, VCCINT %.3f V on average, %.3f to %.3f V" % s["volts"])


def verify(b, m, a):
    """Every job runs on the board and in the software model with the same seed."""
    snr = [2.0, 3.6, 3.8, 3.9, 4.0, 4.1]
    n = max(1, a.frames // a.chunk)
    jobs = [(1000 + a.seed + i, snr[i % len(snr)], [10, 10, 8, 10, 15, 10][i % 6], i % 4 == 3) for i in range(n)]
    hw, hot = [], 0
    b.voltage_range(clear=True)
    for seed, e, it, early in jobs:
        hw.append(b.run(m.table(e), it, seed, a.chunk, early))
        hot = max(hot, b.sensors()[0])
    bad = frames = fe = 0
    with ThreadPoolExecutor(a.threads) as ex:
        sw = ex.map(lambda j: m.run(b.lanes, j[0], j[2], m.table(j[1]), a.chunk, j[3]), jobs)
        for (seed, e, it, early), h, s in zip(jobs, hw, sw):
            ok = all(h[k] == s[k] for k in s) and h["frames"] == a.chunk
            bad += not ok
            frames += h["frames"]
            fe += h["frame_err"]
            if not ok or a.verbose:
                print(f"{'ok  ' if ok else 'DIFF'} seed {seed} {e} dB {it} iterations{' early stop' if early else ''}: board {h} model {s}")
    print(f"{'PASS' if not bad else 'FAIL'}: {frames} frames, {frames * K:.3e} decoded bits, {fe} of the frames "
          f"undecodable, {bad} of {n} runs differ, up to {hot:.0f} C, %.3f to %.3f V" % b.voltage_range())
    return bad


def soak(b, m, a):
    f = b.clock_hz
    b.cool_down(46)
    b.start(m.table(a.ebn0), (a.iters or [10])[0], a.seed, 0, a.early)
    t0 = time.time()
    n = dict(frames=0, frame_err=0)
    try:
        warm = b.sensors()[0]
        while not b.stats()["paused"] and time.time() - t0 < a.seconds:
            time.sleep(0.02)
        print(f"from {warm:.0f} C, first pause to cool down after {time.time() - t0:.1f} s")
        while time.time() - t0 < a.seconds:
            time.sleep(min(a.step, a.seconds))
            s = b.stats()
            for k in n:                       # these two counters have 32 bits
                n[k] += (s[k] - n[k]) % 2**32
            s |= n
            t, v = b.sensors()
            print(f"{time.time() - t0:6.0f} s  {s['frames']:.4e} frames  frame errors {s['frame_err']}  bit errors "
                  f"{s['bit_err']}  BER {s['bit_err'] / max(1, s['frames'] * K):.2e}  "
                  f"{s['frames'] * N_MOTHER * f / s['cycles'] / 1e9:.3f} Gb/s coded, running "
                  f"{100 * s['cycles'] / (s['cycles'] + s['paused']):.0f}% of the time  {t:.1f} C  {v:.3f} V", flush=True)
    finally:
        b.stop()


def curve(b, m, a):
    out = ROOT / "results/fer_board.csv"
    out.parent.mkdir(exist_ok=True)
    rows = ["ebn0_db,iterations,frames,frame_errors,bit_errors,fer,ber,mean_iterations"]
    for e in a.points:
        b.start(m.table(e), a.iters[0] if a.iters else 10, a.seed, 0, a.early)
        t0 = time.time()
        while True:
            time.sleep(0.25)
            s = b.stats()
            if s["frame_err"] >= a.errors or time.time() - t0 > a.seconds:
                break
        b.stop()
        n = s["frames"]
        rows.append(f"{e},{a.iters[0] if a.iters else 10},{n},{s['frame_err']},{s['bit_err']},"
                    f"{s['frame_err'] / n:.3e},{s['bit_err'] / n / K:.3e},{s['iters'] / n:.2f}")
        print(rows[-1], f"  {b.sensors()[0]:.0f} C", flush=True)
    out.write_text("\n".join(rows) + "\n")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("cmd", choices=["demo", "info", "speed", "verify", "soak", "curve"])
    p.add_argument("--port")
    p.add_argument("--errors", type=int, default=100)
    p.add_argument("--points", type=float, nargs="*", default=[3.2, 3.4, 3.6, 3.7, 3.8, 3.9, 4.0, 4.1, 4.2, 4.4, 4.6, 5.0])
    p.add_argument("--early", action="store_true", help="stop a frame once its decisions no longer change")
    p.add_argument("--ebn0", type=float, default=4.2)
    p.add_argument("--iters", type=int, nargs="*", choices=range(1, 64), metavar="1..63")
    p.add_argument("--frames", type=int, default=1_000_000)
    p.add_argument("--chunk", type=int, default=20_000)
    p.add_argument("--seconds", type=float, default=30)
    p.add_argument("--step", type=float, default=5, help="seconds between two lines of a soak run")
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--threads", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    p.add_argument("--verbose", action="store_true")
    a = p.parse_args()
    b = Board(a.port)
    sys.exit(globals()[a.cmd](b, Model(), a) or 0)


if __name__ == "__main__":
    main()
