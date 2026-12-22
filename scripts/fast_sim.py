#!/usr/bin/env python3
"""Run the whole on-chip system in Verilator against its software twin.

Every case compares all counters and the signature of every decoded bit.
"""

import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LANES = os.environ.get("LANES", "48")
BENCH = ROOT / f"build/v{LANES}/Vbench_core"

# Eb/N0 in dB, iterations, frames, seed, clocks between pauses of the source (0 = none),
# early stop
CASES = [
    (4.0, 10, 100, 1, 0, 0),
    (3.8, 10, 400, 2, 0, 0),
    (3.95, 8, 300, 3, 7000, 0),
    (2.0, 10, 200, 4, 0, 0),
    (3.0, 20, 100, 5, 0, 0),
    (0.0, 63, 30, 6, 0, 0),
    (1.0, 1, 200, 7, 0, 0),
    (3.9, 2, 300, 8, 3111, 0),
    (3.5, 5, 300, 9, 0, 0),
    (3.9, 10, 500, 10, 0, 1),
    (4.4, 20, 500, 11, 0, 1),
    (3.7, 40, 200, 12, 20011, 1),
    (4.6, 10, 300, 13, 0, 1),
    (9.0, 10, 300, 14, 0, 1),
]


def run(case):
    p = subprocess.run([str(BENCH), *map(str, case)], capture_output=True, text=True)
    lines = (p.stdout + p.stderr).strip().splitlines()
    return p.returncode == 0 and any("PASS" in l for l in lines), lines


def main():
    ok = True
    with ThreadPoolExecutor(3) as pool:
        for case, (good, lines) in zip(CASES, pool.map(run, CASES)):
            its = int(re.search(r"iterations (\d+)/", " ".join(lines))[1]) / case[2]
            good &= (its < case[1]) == bool(case[5])       # early stop must really stop early
            ok &= good
            print(f"{'PASS' if good else 'FAIL'}  P={LANES} Eb/N0 {case[0]} dB, {case[1]} iterations, {case[2]} frames, seed {case[3]}{', source paused at times' if case[4] else ''}{', early stop after ' + format(its, '.1f') if case[5] else ''}")
            if not good:
                print("\n".join("      " + l for l in lines[-12:]))
    print("fast sim:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)


main()
