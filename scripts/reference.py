#!/usr/bin/env python3
"""Error rate of the conventional decoder (build/conventional) against noise."""
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

# Eb/N0, frame errors to stop at, frames at most
POINTS = [(3.2, 30, 2000), (3.4, 60, 3000), (3.5, 60, 3000), (3.6, 100, 8000), (3.7, 100, 20000),
          (3.8, 100, 100000), (3.9, 60, 400000), (4.0, 60, 400000)]


def point(p):
    return subprocess.run(["build/conventional", str(p[0]), "10", str(p[1]), str(p[2]), "20"],
                          check=True, capture_output=True, text=True).stdout


with ThreadPoolExecutor(3) as ex, open(sys.argv[1], "w") as f:
    f.write("ebn0_db,iterations,frames,frame_errors,fer,ber\n")
    for line in ex.map(point, POINTS):
        f.write(",".join(line.split()) + "\n")
