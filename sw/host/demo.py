"""Live terminal demo: board against this computer, error-rate curve, bit-exact check."""
import math
import os
import sys
import time

from board import K, N_MOTHER, N_SENT

BOLD, DIM, CYAN, GREEN, AMBER, OFF = (
    ("\033[1m", "\033[2m", "\033[36m", "\033[32m", "\033[33m", "\033[0m") if sys.stdout.isatty() else ("",) * 6)
TTY = sys.stdout.isatty()

# Published decoders for the same code (N = 10368, K = 8448), Gb/s coded x iterations.
# Sources and conditions are in results/comparison.txt
PUBLISHED = (("Virtex-7, 2020", 31.7), ("UltraScale+, 2020", 49.1), ("28 nm ASIC, 2023", 97.7))


def cpu_name():
    try:
        with open("/proc/cpuinfo") as f:
            return next(l.split(":")[1].strip() for l in f if l.startswith("model name"))
    except (OSError, StopIteration):
        return "this computer"


def bar(value, full, width=46):
    return "█" * max(1, round(width * value / full))


def title(n, text):
    print(f"\n{BOLD}{n}. {text}{OFF}")


def race(b, m, iters, seconds):
    title(1, f"The same decoder on the FPGA and on this computer, {iters} iterations")
    f = b.clock_hz

    def measure(early):
        b.start(m.table(4.2), iters, 1, 0, early)
        time.sleep(seconds / 2)
        s = b.stats()
        b.stop()
        return s, s["frames"] * f / s["cycles"]

    s, hw = measure(False)
    e, hw_early = measure(True)
    cores = os.cpu_count() or 1
    print(f"  {DIM}CPU: {cpu_name()}, {cores} threads with AVX2{OFF}", flush=True)
    sw = m.cpu_speed(iters, cores, seconds)
    top = max(hw, hw_early, sw)
    rows = (("FPGA", hw, CYAN), ("FPGA, early stop", hw_early, CYAN), (f"CPU, {cores} cores", sw, AMBER))
    for name, fps, colour in rows:
        print(f"  {name:18s} {colour}{bar(fps, top):46s}{OFF} {fps * N_MOTHER / 1e9:7.3f} Gb/s coded "
              f"{fps * K / 1e9:7.3f} Gb/s data {fps:11,.0f} frames/s")
    print(f"  {GREEN}{hw / sw:.0f} times faster{OFF} at {f / 1e6:.0f} MHz, counted by the chip's own cycle counter "
          f"({s['frames']:,} frames in {s['cycles']:,} clocks).\n  Early stop: {e['iters'] / e['frames']:.1f} iterations on average")
    ours = hw * N_MOTHER * iters / 1e9
    print(f"\n  {DIM}Against published 5G decoders on the same code, Gb/s x iterations{OFF}")
    full = max(ours, *(v for _, v in PUBLISHED))
    for name, v, colour in (("this board", ours, CYAN), *((n, v, AMBER) for n, v in PUBLISHED)):
        print(f"  {name:18s} {colour}{bar(v, full):46s}{OFF} {v:6.1f}")
    print(f"  {DIM}The published ones switch between code sizes at run time, this one is built for one size.{OFF}")
    return hw, sw


def curve(b, m, iters, points, seconds, sw_fps):
    title(2, "Frame error rate while noise is turned down, live from the board")
    print(f"  {'Eb/N0':>7s} {'channel BER':>12s} {'decoded BER':>12s} {'FER':>9s}  {'frames':>11s}  CPU would need")
    total = 0
    for e in points:
        b.start(m.table(e), iters, int(e * 1000), 0)
        t0 = time.time()
        while True:
            time.sleep(0.1)
            s = b.stats()
            done = time.time() - t0 >= seconds
            n, fe = max(1, s["frames"]), s["frame_err"]
            fer = fe / n
            depth = -math.log10(fer) if fe else -math.log10(1 / n)
            cell = f"{fer:9.1e}" if fe else f"<{1 / n:8.1e}"
            line = (f"  {e:5.2f}dB {s['raw_err'] / (n * N_SENT):12.2e} {s['bit_err'] / (n * K):12.2e} {cell}  {n:11,d}  "
                    f"{n / sw_fps:6.0f} s  {CYAN}{'▪' * round(4 * depth)}{OFF}{'' if fe else ' no errors'}")
            if TTY or done:
                print("\r\033[K" * TTY + line, end="\n" if done else "", flush=True)
            if done:
                break
        b.stop()
        total += n
    t, _ = b.sensors()
    print(f"  chip now at {t:.0f} C; above 80 C it pauses by itself, the speed figures leave pauses out")
    print(f"  {total * K / 8e9:,.1f} GB of data decoded in {len(points) * seconds:.0f} s, longer blue bars are better")


def check(b, m, iters, frames):
    title(3, f"Is it right? {frames:,} frames again in the software model, same seed")
    for e, early in ((3.8, False), (4.0, True)):
        t = m.table(e)
        hw = b.run(t, iters, 77, frames, early)
        sw = m.run(b.lanes, 77, iters, t, frames, early)
        same = all(hw[k] == sw[k] for k in sw)
        print(f"  {e:.1f} dB  board signature {hw['sig']:016x}  model {sw['sig']:016x}  "
              f"{hw['bit_err']}/{sw['bit_err']} bit errors  {GREEN if same else AMBER}{'IDENTICAL' if same else 'DIFFERENT'}{OFF}")
        if not same:
            return 1
    return 0


def demo(b, m, a):
    iters = (a.iters or [10])[0]
    t, v = b.sensors()
    if t > 60:
        print(f"{DIM}the chip has no heat sink and is at {t:.0f} C, waiting for 60 C ...{OFF}")
        t = b.cool_down(60)
    print(f"{BOLD}5G NR LDPC decoder on an Artix-7 100T{OFF}  base graph 1, Z = 384, {K} data bits per frame, rate 0.88")
    print(f"{b.lanes} x 5 check rows per clock, {b.frames_in_flight} frames interleaved, "
          f"{b.clock_hz / 1e6:.2f} MHz, chip {t:.0f} C, {v:.2f} V")
    _, sw = race(b, m, iters, 3)
    curve(b, m, iters, [3.2, 3.6, 3.8, 3.9, 4.0, 4.1, 4.2, 4.3], 1.5, sw)
    bad = check(b, m, iters, 20_000)
    print()
    return bad
