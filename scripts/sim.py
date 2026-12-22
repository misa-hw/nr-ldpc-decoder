#!/usr/bin/env python3
"""Compile and run UVM testbenches with xsim.

  sim.py run TB TEST [--seed N] [--gui] [--waves] [--verbosity V]
  sim.py regress [--seeds N] [--jobs J] [--tb TB ...] [--list verif/regress.txt]
"""

import argparse
import os
import random
import re
import shlex
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SIM = ROOT / "sim"
XILINX = Path(os.environ.get("XILINX", Path.home() / "Xilinx/2026.1/Vivado"))
LANES = os.environ.get("LANES", "48")
XPM = ["xpm_cdc/hdl/xpm_cdc.sv", "xpm_memory/hdl/xpm_memory.sv", "xpm_fifo/hdl/xpm_fifo.sv"]


def sh(cmd, cwd, log):
    full = f"source {XILINX}/settings64.sh >/dev/null && {cmd}"
    with open(log, "a") as f:
        f.write(f"$ {cmd}\n")
        f.flush()
        return subprocess.run(["bash", "-c", full], cwd=cwd, stdout=f, stderr=subprocess.STDOUT).returncode


def read_filelist(tb):
    fl = ROOT / "verif" / "tb" / tb / "files.f"
    files = []
    for line in fl.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            files.append(ROOT / line)
    return files


def build(tb):
    wd = SIM / tb
    wd.mkdir(parents=True, exist_ok=True)
    log = wd / "build.log"
    log.write_text("")
    files = read_filelist(tb)
    incs = sorted({str(f.parent) for f in files})
    inc_args = " ".join(f"-i {shlex.quote(i)}" for i in incs)
    xpm = " ".join(str(XILINX / "data/ip/xpm" / x) for x in XPM)
    glbl = XILINX / "data/verilog/src/glbl.v"
    srcs = " ".join(shlex.quote(str(f)) for f in files)
    dpi = ROOT / "verif/dpi/nr_dpi.cpp"
    steps = [
        f"xsc {dpi} {ROOT}/model/libnr.cpp --gcc_compile_options '-std=c++17 -O2 -mavx2 -I{ROOT}/model' -o nr_dpi",
        f"xvlog -sv -work xpm {xpm} --nolog",
        f"xvlog {glbl} --nolog",
        f"xvlog -sv -L uvm -d LANES={LANES} {inc_args} {srcs} --nolog",
        f"xelab tb_{tb} glbl -L uvm -L xpm -L unisims_ver -timescale 1ns/1ps "
        f"-sv_lib nr_dpi -debug typical -s tb_{tb} --nolog",
    ]
    for s in steps:
        if sh(s, wd, log) != 0:
            print(f"BUILD FAILED: {tb} (see {log.relative_to(ROOT)})")
            return False
    return True


def run(tb, test, seed, verbosity="UVM_LOW", gui=False, waves=False, extra=""):
    log = SIM / tb / f"{test}_{seed}.log"
    log.write_text("")
    # Private run directory with its own snapshot copy: xsim writes the run
    # arguments into the snapshot, so parallel runs must not share one.
    wd = SIM / tb / "run" / f"{test}_{seed}"
    if wd.exists():
        shutil.rmtree(wd)
    snap = SIM / tb / "xsim.dir"
    shutil.copytree(snap / f"tb_{tb}", wd / "xsim.dir" / f"tb_{tb}")
    shutil.copy(snap / "xsim.version", wd / "xsim.dir")
    for m in (SIM / tb).glob("**/nr_dpi.so"):
        shutil.copy(m, wd)
        break
    for m in (ROOT / "verif/tb" / tb).glob("*.txt"):       # input of the ADC model
        shutil.copy(m, wd)
    args = f"--testplusarg UVM_TESTNAME={test} --testplusarg UVM_VERBOSITY={verbosity} -sv_seed {seed}"
    args += f" --testplusarg GRAPH={ROOT}/model/bg1_z384.txt"
    for e in extra.split():
        args += f" --testplusarg {e}"
    if gui:
        mode = "-gui"
    elif waves:
        tcl = wd / "waves.tcl"
        tcl.write_text("log_wave -recursive *\nrun all\nquit\n")
        mode = f"-tclbatch {tcl} -wdb {test}_{seed}.wdb"
    else:
        mode = "-R"
    # xsim occasionally dies on start under parallel load; retry only that
    for _ in range(3):
        log.write_text("")
        sh(f"xsim tb_{tb} {mode} {args} --nolog", wd, log)
        txt = log.read_text()
        if "Abnormal program termination" not in txt or "UVM_INFO" in txt:
            break
    if f"Running test {test}" not in txt:
        txt += "\nERROR: [sim.py] log does not show the requested test\n"
    ok = "TEST PASSED" in txt and not re.search(r"UVM_(FATAL|ERROR) @|UVM_(FATAL|ERROR) .*@ \d|^(Fatal|Error):|ERROR: \[", txt, re.M)
    if ok and not (gui or waves):
        shutil.rmtree(wd)
    return ok, log


# Bins of the covergroup in nr_scoreboard.svh. Every one has to be hit in a regression.
GOALS = {"dec": {"snr": 4, "iters": 4, "gap": 3, "early": 2, "used": 3, "fail": 2}}


def coverage(tb, logs):
    want = {f"{p}[{i}]" for p, n in GOALS.get(tb, {}).items() for i in range(n)}
    if not want:
        return True
    hit = {b for l in logs for m in re.findall(r"\[COVER\](.*)", l.read_text()) for b in m.split()}
    print(f"{tb}: {len(want & hit)} of {len(want)} coverage bins hit", *sorted(want - hit))
    return want <= hit


def cmd_run(a):
    if not a.no_build and not build(a.tb):
        sys.exit(1)
    seed = a.seed if a.seed is not None else random.randrange(1, 1 << 30)
    ok, log = run(a.tb, a.test, seed, a.verbosity, a.gui, a.waves, a.plusargs)
    print(f"{'PASS' if ok else 'FAIL'}  {a.tb:8s} {a.test:28s} seed={seed}  {log.relative_to(ROOT)}")
    sys.exit(0 if ok else 1)


def cmd_regress(a):
    jobs = []
    for line in (ROOT / a.list).read_text().splitlines():
        line = line.split("#", 1)[0].split()
        if not line:
            continue
        tb, test = line[0], line[1]
        if a.tb and tb not in a.tb:
            continue
        n = int(line[2]) if len(line) > 2 else 1
        jobs += [(tb, test) for _ in range(n * a.seeds)]
    if not jobs:
        sys.exit("no tests selected")
    tbs = sorted({tb for tb, _ in jobs})
    for tb in tbs:
        if not build(tb):
            sys.exit(1)
    rng = random.Random(a.seed)
    work = [(tb, test, rng.randrange(1, 1 << 30)) for tb, test in jobs]
    with ThreadPoolExecutor(a.jobs) as ex:
        res = list(ex.map(lambda w: (w, run(*w)), work))
    fails = 0
    for (tb, test, seed), (ok, log) in res:
        print(f"{'PASS' if ok else 'FAIL'}  {tb:8s} {test:28s} seed={seed}")
        fails += not ok
    print(f"\n{len(res) - fails}/{len(res)} passed")
    for tb in tbs:
        fails += not coverage(tb, [log for (t, _, _), (_, log) in res if t == tb])
    sys.exit(1 if fails else 0)


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("tb")
    r.add_argument("test")
    r.add_argument("--seed", type=int)
    r.add_argument("--verbosity", default="UVM_LOW")
    r.add_argument("--gui", action="store_true")
    r.add_argument("--waves", action="store_true")
    r.add_argument("--no-build", action="store_true")
    r.add_argument("--plusargs", default="")
    g = sub.add_parser("regress")
    g.add_argument("--list", default="verif/regress.txt")
    g.add_argument("--seeds", type=int, default=1)
    g.add_argument("--seed", type=int, default=1)
    g.add_argument("--tb", nargs="*", help="only these testbenches")
    g.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 2) // 2))
    a = ap.parse_args()
    cmd_run(a) if a.cmd == "run" else cmd_regress(a)


if __name__ == "__main__":
    main()
