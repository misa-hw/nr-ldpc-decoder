#!/usr/bin/env python3
"""Map the base graph onto processing slots and write rtl/core/sched_pkg.sv.

Time steps 0..3 process rows 1 (+4), 0, 2, 3. A slot handles one column per step.
Columns are grouped by the step in which they are absent. A chain of three slots
serves one column of each group: slot A takes the column that is absent next, B and
C the other two, so every slot always reads the same memory and needs one of only
four alignments.
"""
import sys
from pathlib import Path

Z = 384
ROW_AT = [1, 0, 2, 3]
ROOT = Path(__file__).resolve().parent.parent


def load():
    g = {}
    for line in (ROOT / "model/bg1_z384.txt").read_text().splitlines():
        if line and line[0] != "#":
            r, c, s = map(int, line.split())
            g[r, c] = s % Z
    return g


def build(g):
    # Renumber the checks of each row so that column 0 always has shift 0
    sh = {(r, c): (s - g[r, 0]) % Z for (r, c), s in g.items()}
    absent = [[c for c in range(2, 22) if (ROW_AT[t], c) not in g] for t in range(4)]
    assert all(len(a) == 5 for a in absent)

    col = [[None] * 4 for _ in range(20)]   # col[slot][step]
    src = list(range(20))                   # slot whose results this slot reads
    for t in range(4):
        col[0][t] = 0
        col[1][t] = 1
    for j in range(5):
        a, b, c = 2 + 3 * j, 3 + 3 * j, 4 + 3 * j
        src[a], src[b], src[c] = b, c, a
        for t in range(4):
            for k, s in enumerate((a, b, c), 1):
                col[s][t] = absent[(t + k) % 4][j]
    col[17] = [22, 22, None, 22]
    col[18] = [23, 23, 25, 25]
    col[19] = [24, None, 24, None]

    row_of = lambda c, t: 4 if (c == 1 and t == 0) else ROW_AT[t]
    for t in range(4):
        used = sorted(c for c in (col[s][t] for s in range(20)) if c is not None and not (c == 1 and t == 0))
        assert used == sorted(c for (r, c) in g if r == ROW_AT[t]), f"step {t}"

    act = [[int(col[s][t] is not None) for t in range(4)] for s in range(20)]
    wreg = [[0] * 4 for _ in range(20)]
    deep = [0] * 20
    for j in range(5):
        deep[2 + 3 * j] = 1
        wreg[2 + 3 * j] = [t % 2 for t in range(4)]
    deep[18] = 1
    wreg[18] = [0, 0, 1, 1]

    dist = [[0] * 4 for _ in range(20)]
    rreg = [[0] * 4 for _ in range(20)]
    first = [[0] * 4 for _ in range(20)]
    for s in range(20):
        for t in range(4):
            c = col[s][t]
            if c is None:
                continue
            # previous step at which this column was processed
            for back in range(1, 5):
                p = (t - back) % 4
                w = [q for q in range(20) if col[q][p] == c]
                if w:
                    break
            assert w == [src[s]], (s, t, c, w)
            dist[s][t] = (sh[row_of(c, t), c] - sh[row_of(c, p), c]) % Z
            rreg[s][t] = wreg[src[s]][p]
            first[s][t] = int(p >= t)
            # nobody else may write this region between the write and the read
            for m in range(1, back):
                q = (p + m) % 4
                assert not (act[src[s]][q] and wreg[src[s]][q] == rreg[s][t]), "overwritten"

    where = lambda c, pred: next((s, t) for t in pred for s in range(20) if col[s][t] == c)
    # Channel buses: bus j feeds chain j, bus 5 the three parity slots
    bus = []
    for j in range(5):
        c3, c0, c1, c2 = absent[3][j], absent[0][j], absent[1][j], absent[2][j]
        bus.append([c3, c0, c1, c2])
    bus.append([22, 23, 25, 24])
    ch = []
    seen = set()
    for b in range(6):
        for k in range(4):
            c = bus[b][k]
            s, t = where(c, range(4))
            assert t <= k and first[s][t] and (s, k) not in seen
            seen.add((s, k))
            ch.append((b, k, c, s, t, sh[ROW_AT[t], c]))
    assert sorted(x[2] for x in ch) == list(range(2, 26))

    hard = []
    for c in range(22):
        s, t = where(c, (3, 2, 1, 0))
        hard.append((s, t, (Z - sh[ROW_AT[t], c]) % Z))
    return dict(act=act, src=src, dist=dist, wreg=wreg, rreg=rreg, first=first, deep=deep,
                ch=ch, hard=hard, sh=sh)


def packed(v, width):
    """Nested list to a packed constant, element 0 in the lowest bits."""
    if isinstance(v, (list, tuple)):
        return "{" + ", ".join(packed(x, width) for x in reversed(v)) + "}"
    return f"{width}'d{int(v)}"


def param(name, v, width):
    dims, x = "", v
    while isinstance(x, (list, tuple)):
        dims += f"[{len(x) - 1}:0]"
        x = x[0]
    if width > 1:
        dims += f"[{width - 1}:0]"
    if isinstance(v[0], (list, tuple)):
        rows = [packed(x, width) for x in reversed(v)]
        body = "{\n    " + ",\n    ".join(rows) + "\n  }"
    else:
        body = packed(v, width)
    return f"  localparam logic {dims} {name} = {body};\n"


def emit(g, d):
    chld = [[0] * 4 for _ in range(20)]
    cht = [[0] * 4 for _ in range(20)]
    chbus = [0] * 20
    chfirst = [[0] * 4 for _ in range(20)]
    col_bus, col_win, col_sh = [0] * 27, [0] * 27, [0] * 27
    for b, k, c, s, t, sh in d["ch"]:
        chld[s][k], cht[s][k], chbus[s] = 1, t, b
        chfirst[s][t] = 1
        col_bus[c], col_win[c], col_sh[c] = b, k, sh
    col_bus[26], col_sh[26] = 6, d["sh"][4, 26]
    enc = [[(Z - g[r, c]) % Z if (r, c) in g else 511 for c in range(22)] for r in range(5)]
    hout = [[0] * 4 for _ in range(20)]
    for s, t, _ in d["hard"]:
        hout[s][t] = 1
    L = ["// Generated by scripts/gen_schedule.py from model/bg1_z384.txt. Index [slot][step].",
         "package sched_pkg;\n",
         "  // Slot is active, read and write region, first use of the column in an iteration"]
    p = L.append
    p(param("ACT", d["act"], 1))
    p(param("RREG", d["rreg"], 1))
    p(param("WREG", d["wreg"], 1))
    p(param("FIRST", d["first"], 1))
    p("  // Cyclic distance between the previous row of a column and this one")
    p(param("DIST", d["dist"], 9))
    p("  // Slot whose results are read, and whether that memory holds two columns")
    p("  localparam int SRC [20] = '{" + ", ".join(map(str, d["src"])) + "};\n")
    p(param("DEEP", d["deep"], 1))
    p("  // Channel loading: bus, active windows, message address and first use")
    p("  localparam int CH_BUS [20] = '{" + ", ".join(map(str, chbus)) + "};\n")
    p(param("CH_LOAD", chld, 1))
    p(param("CH_STEP", cht, 2))
    p(param("CH_FIRST", chfirst, 1))
    p("  // Codeword columns: channel bus (6 = row 4 parity), window, alignment")
    p(param("COL_BUS", col_bus, 3))
    p(param("COL_WIN", col_win, 2))
    p(param("COL_SHIFT", col_sh, 9))
    p("  // Hard decisions: where each information column ends up")
    p(param("HARD", hout, 1))
    p(param("HARD_SLOT", [h[0] for h in d["hard"]], 5))
    p(param("HARD_SEL", [int(h[1] == 3) for h in d["hard"]], 1))
    p(param("HARD_SHIFT", [h[2] for h in d["hard"]], 9))
    p("  // Encoder: right rotation of each information column per row, 511 = no edge")
    p(param("ENC", enc, 9))
    p("endpackage")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    g = load()
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "rtl/core/sched_pkg.sv"
    out.write_text(emit(g, build(g)))
