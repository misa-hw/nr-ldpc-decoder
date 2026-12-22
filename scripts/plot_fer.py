#!/usr/bin/env python3
"""results/fer.svg: frame error rate of the board and of a conventional decoder."""
import csv
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
W, H, L, R, T, B = 760, 470, 78, 26, 70, 56
X0, X1, Y0, Y1 = 3.2, 5.0, 0, -6          # dB, log10 of the error rate
INK, INK2, GRID, SURFACE = "#191919", "#666666", "#e6e6e6", "#ffffff"
SERIES = [("fer_board.csv", "#257de0", "this decoder, 3-bit messages", "measured on the board"),
          ("fer_reference.csv", "#f47230", "conventional, 6-bit messages", "8-bit values, simulated")]


def x(e):
    return L + (e - X0) / (X1 - X0) * (W - L - R)


def y(fer):
    return T + (math.log10(fer) - Y0) / (Y1 - Y0) * (H - T - B)


def text(px, py, s, size=12, fill=INK2, anchor="start", weight=400):
    return f'<text x="{px:.1f}" y="{py:.1f}" font-size="{size}" fill="{fill}" text-anchor="{anchor}" font-weight="{weight}">{s}</text>'


o = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" font-family="DejaVu Sans, Segoe UI, sans-serif">',
     f'<rect width="{W}" height="{H}" fill="{SURFACE}"/>',
     text(20, 28, "Coarse messages cost about 0.2 dB and leave an error floor", 16, INK, weight=600),
     text(20, 48, "Frame error rate after 10 iterations, 5G base graph 1, Z = 384, 8448 data bits, rate 0.88")]
for d in range(Y0, Y1 - 1, -1):
    py = y(10.0 ** d)
    o.append(f'<line x1="{L}" x2="{W - R}" y1="{py:.1f}" y2="{py:.1f}" stroke="{GRID}"/>')
    sup = "".join("⁻" if c == "-" else "⁰¹²³⁴⁵⁶⁷⁸⁹"[int(c)] for c in str(d))
    o.append(text(L - 10, py + 4, "1" if d == 0 else f"10{sup}", anchor="end"))
for i in range(10):
    e = X0 + 0.2 * i
    o.append(text(x(e), H - B + 20, f"{e:.1f}", anchor="middle"))
o.append(text((L + W - R) / 2, H - 14, "Eb/N0 in dB", anchor="middle"))
o.append(f'<line x1="{L}" x2="{W - R}" y1="{y(0.1):.1f}" y2="{y(0.1):.1f}" stroke="{INK2}" stroke-dasharray="4 4"/>')
o.append(text(W - R, y(0.1) - 7, "typical 5G operating point, retransmission does the rest", 11, anchor="end"))
for name, colour, label, sub in SERIES:
    rows = [r for r in csv.DictReader(open(ROOT / "results" / name)) if float(r["frame_errors"]) > 0 and r["iterations"] == "10"]
    pts = [(x(float(r["ebn0_db"])), y(float(r["fer"])), r) for r in rows]
    o.append(f'<polyline fill="none" stroke="{colour}" stroke-width="2" stroke-linejoin="round" points="{" ".join(f"{a:.1f},{b:.1f}" for a, b, _ in pts)}"/>')
    for a, b, r in pts:
        o.append(f'<circle cx="{a:.1f}" cy="{b:.1f}" r="4.5" fill="{colour}" stroke="{SURFACE}" stroke-width="2">'
                 f'<title>{r["ebn0_db"]} dB: {float(r["fer"]):.1e}, {r["frame_errors"]} errors in {r["frames"]} frames</title></circle>')
    if name == "fer_board.csv":
        a, b = x(4.32), y(4e-4)
    else:
        a, b = x(3.3), y(2.5e-4)
    o.append(f'<circle cx="{a:.1f}" cy="{b - 4:.1f}" r="4.5" fill="{colour}"/>')
    o.append(text(a + 11, b, label, 12, INK, weight=600))
    o.append(text(a + 11, b + 16, sub, 11))
o.append("</svg>")
(ROOT / "results/fer.svg").write_text("\n".join(o) + "\n")
