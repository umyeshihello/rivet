#!/usr/bin/env python3
"""Draw bench/results.json as bench/chart-light.svg and bench/chart-dark.svg."""
import json, os

HERE = os.path.dirname(os.path.abspath(__file__))
results = json.load(open(os.path.join(HERE, "results.json")))
ROWS = [("run alpine", "Run Alpine", "run --rm /bin/true"),
        ("run debian", "Run Debian slim", "run --rm /bin/true"),
        ("exec", "Exec", "in a running container")]
THEMES = {"light": dict(surface="#ffffff", ink="#191919", muted="#666666", grid="#c8c8c8", rivet="#257de0", podman="#f47230"),
          "dark": dict(surface="#191919", ink="#efefef", muted="#9c9c9c", grid="#4a4a4a", rivet="#338ced", podman="#e76624")}
W, LEFT, RIGHT, TOP, ROW, BAR = 760, 190, 70, 92, 68, 20
top = max(results[key][e]["median"] for key, *_ in ROWS for e in ("rivet", "podman"))
scale = (W - LEFT - RIGHT) / top
bottom = TOP + ROW * len(ROWS)

for mode, c in THEMES.items():
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {bottom}" role="img" '
           'font-family="system-ui,-apple-system,Segoe UI,Helvetica,Arial,sans-serif">',
           '<title>Median container latency in milliseconds, Rivet and Podman</title>',
           f'<rect width="{W}" height="{bottom}" rx="8" fill="{c["surface"]}"/>']
    def text(x, y, s, size=13, fill="ink", anchor="start", weight=400):
        out.append(f'<text x="{x:.1f}" y="{y}" font-size="{size}" fill="{c[fill]}" text-anchor="{anchor}" font-weight="{weight}">{s}</text>')
    text(20, 32, "Container latency", 17, weight=600)
    text(20, 54, "Median milliseconds, lower is better", 13, "muted")
    for x, e in ((W - 190, "rivet"), (W - 105, "podman")):
        out.append(f'<rect x="{x}" y="22" width="12" height="12" rx="3" fill="{c[e]}"/>')
        text(x + 18, 33, e.capitalize())
    out.append(f'<rect x="{LEFT - 1}" y="{TOP - 8}" width="1" height="{bottom - TOP - 8}" fill="{c["grid"]}"/>')
    for i, (key, name, detail) in enumerate(ROWS):
        y = TOP + i * ROW
        text(20, y + 18, name, 14, weight=600)
        text(20, y + 36, detail, 12, "muted")
        for j, e in enumerate(("rivet", "podman")):
            value, by = results[key][e]["median"], y + j * (BAR + 2)
            w, r = value * scale, min(4, value * scale)
            out.append(f'<path d="M{LEFT} {by}h{w - r:.1f}a{r:.1f} {r:.1f} 0 0 1 {r:.1f} {r:.1f}v{BAR - 2 * r:.1f}'
                       f'a{r:.1f} {r:.1f} 0 0 1 -{r:.1f} {r:.1f}h-{w - r:.1f}z" fill="{c[e]}"/>')
            text(LEFT + w + 8, by + 15, str(int(value + 0.5)) if value >= 10 else f"{value:.1f}")
    out.append("</svg>")
    with open(os.path.join(HERE, f"chart-{mode}.svg"), "w") as f:
        f.write("\n".join(out) + "\n")
