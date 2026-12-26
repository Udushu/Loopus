"""Renders the proposed Loopus Home Screen widget as static HTML mockups (synthetic data only).

Tokens are the Sage palette from DESIGN.md; chart line colours from ADR 0020. Inter Display stands in for SF Pro,
which only exists on Apple devices. Run: python3 build.py, then shoot.js renders PNGs.
"""
import math, pathlib

OUT = pathlib.Path(__file__).parent

T = {
    "dark": dict(ground="#0D1315", plate="#151D20", ink="#E3E8E4", ink2="#9AA6A0", hair="#2A3538", accent="#93B79D",
                 accentSoft="#5F7F68", range="#16211D", tight="#25392E", amber="#E9B44C", red="#EF5B55",
                 high="#CDB17A", highWash="#352E20", low="#D69384", lowWash="#3A2521", rangeEdge="#3C4E44"),
    "light": dict(ground="#EEF0EC", plate="#F7F8F5", ink="#1B2629", ink2="#55625D", hair="#C6CDC7", accent="#4F7559",
                  accentSoft="#7F9C86", range="#DCE3DB", tight="#C2CFC3", amber="#A66E00", red="#A61C28",
                  high="#7A6230", highWash="#ECE3CC", low="#8E4A3E", lowWash="#EAD5CE", rangeEdge="#A9B6AB"),
    "glass": dict(ground="transparent", plate="transparent", ink="rgba(255,255,255,0.96)", ink2="rgba(255,255,255,0.62)",
                  hair="rgba(255,255,255,0.18)", accent="rgba(255,255,255,0.9)", accentSoft="rgba(255,255,255,0.4)",
                  range="rgba(255,255,255,0.09)", tight="rgba(255,255,255,0.15)", amber="rgba(255,255,255,0.96)",
                  red="rgba(255,255,255,0.96)", high="rgba(255,255,255,0.96)", highWash="rgba(255,255,255,0.14)",
                  low="rgba(255,255,255,0.96)", lowWash="rgba(255,255,255,0.14)", rangeEdge="rgba(255,255,255,0.35)"),
}
LOW, HIGH, TIGHT_HIGH = 3.9, 10.0, 7.8
NOW = 21 * 60 + 31  # 21:31, minutes of the day


def keyed(points, start, end, step=5, gaps=()):
    """Readings every `step` minutes by linear interpolation of (minute, value) keys, with a small fixed wobble."""
    out = []
    t = start
    while t <= end:
        if not any(a <= t < b for a, b in gaps):
            for (t0, v0), (t1, v1) in zip(points, points[1:]):
                if t0 <= t <= t1:
                    v = v0 + (v1 - v0) * (t - t0) / (t1 - t0)
                    break
            out.append((t, v + 0.12 * math.sin(t * 0.37)))
        t += step
    return out


SCENES = {
    "in-range": dict(
        readings=keyed([(NOW - 180, 7.0), (NOW - 135, 8.1), (NOW - 105, 7.9), (NOW - 75, 9.4), (NOW - 50, 7.6),
                        (NOW - 20, 5.6), (NOW - 8, 5.2), (NOW - 2, 5.5)], NOW - 180, NOW - 2, gaps=[(NOW - 112, NOW - 96)]),
        forecast=[(NOW - 2, 5.5), (NOW + 18, 5.3), (NOW + 40, 5.8), (NOW + 58, 6.1)],
        value="5.5", arrow=0, delta="−0.2 / 5 min", status="In range", age="2 min ago", iob="1.2 U", loopAge="3m",
        stale=False, loopWarn=False),
    "above": dict(
        readings=keyed([(NOW - 180, 6.2), (NOW - 120, 6.8), (NOW - 70, 7.4), (NOW - 40, 9.3), (NOW - 15, 10.9),
                        (NOW - 3, 11.4)], NOW - 180, NOW - 3),
        forecast=[(NOW - 3, 11.4), (NOW + 20, 12.1), (NOW + 40, 12.0), (NOW + 57, 11.3)],
        value="11.4", arrow=-45, delta="+0.5 / 5 min", status="Above range", age="3 min ago", iob="3.4 U", loopAge="2m",
        stale=False, loopWarn=False),
    "stale": dict(
        readings=keyed([(NOW - 180, 6.4), (NOW - 120, 7.2), (NOW - 80, 6.6), (NOW - 40, 6.0), (NOW - 23, 6.2)],
                       NOW - 180, NOW - 23),
        forecast=[], value="6.2", arrow=None, delta=None, status=None, age="23m", iob="0.8 U", loopAge="24m",
        stale=True, loopWarn=True),
}


def fmt_hour(m):
    h = (m // 60) % 24
    return f"{(h - 1) % 12 + 1} {'AM' if h < 12 else 'PM'}"


def zone(v):
    return "above" if v > HIGH else "below" if v < LOW else "within"


def chart(scene, c, x0, y0, w, h, past=180, future=60, ymin=2.6, ymax=12.8, labels=True, edge_labels=True, mono=False):
    span = past + future
    X = lambda t: x0 + (t - (NOW - past)) / span * w
    Y = lambda v: y0 + (ymax - min(max(v, ymin), ymax)) / (ymax - ymin) * h
    nowx = X(NOW)
    s = []
    # Range band and tight range, with hairline edges.
    s.append(f'<rect x="{x0}" y="{Y(HIGH):.1f}" width="{w}" height="{Y(LOW) - Y(HIGH):.1f}" fill="{c["range"]}"/>')
    s.append(f'<rect x="{x0}" y="{Y(TIGHT_HIGH):.1f}" width="{w}" height="{Y(LOW) - Y(TIGHT_HIGH):.1f}" fill="{c["tight"]}"/>')
    dash = ' stroke-dasharray="2 3"' if mono else ''
    for v in (HIGH, LOW):
        s.append(f'<line x1="{x0}" x2="{x0 + w}" y1="{Y(v):.1f}" y2="{Y(v):.1f}" stroke="{c["rangeEdge"]}" stroke-width="1"{dash}/>')
    if edge_labels:
        s.append(f'<text x="{x0 + 2}" y="{Y(HIGH) - 3:.1f}" class="edge" fill="{c["ink2"]}">10.0</text>')
        s.append(f'<text x="{x0 + 2}" y="{Y(LOW) + 11:.1f}" class="edge" fill="{c["ink2"]}">3.9</text>')
    # Hour ticks and labels.
    if labels:
        first = (NOW - past) // 60 * 60 + 60
        for m in range(first, NOW - 40, 60):
            x = X(m)
            s.append(f'<line x1="{x:.1f}" x2="{x:.1f}" y1="{y0 + h}" y2="{y0 + h + 4}" stroke="{c["ink2"]}" stroke-width="1"/>')
            s.append(f'<text x="{x:.1f}" y="{y0 + h + 15}" class="tick" fill="{c["ink2"]}" text-anchor="middle">{fmt_hour(m)}</text>')
        s.append(f'<text x="{nowx:.1f}" y="{y0 + h + 15}" class="tick now" fill="{c["ink"]}" text-anchor="middle">now</text>')
    # Now rule.
    s.append(f'<line x1="{nowx:.1f}" x2="{nowx:.1f}" y1="{y0 - 2}" y2="{y0 + h}" stroke="{c["ink2"]}" stroke-width="1" stroke-dasharray="1 2.5"/>')
    if labels:
        s.append(f'<text x="{x0 + w}" y="{y0 + h + 15}" class="tick" fill="{c["ink2"]}" text-anchor="end">+1 h</text>')
    # Gaps: hatched, never blank.
    pts = [(t, v) for t, v in scene["readings"] if t >= NOW - past]
    hatch_spans = [(a[0], b[0]) for a, b in zip(pts, pts[1:]) if b[0] - a[0] > 10]
    if scene["stale"]:
        hatch_spans.append((pts[-1][0], NOW))
    for a, b in hatch_spans:
        s.append(f'<rect x="{X(a) + 1:.1f}" y="{y0}" width="{X(b) - X(a) - 2:.1f}" height="{h}" fill="url(#hatch-{id(c)})"/>')
    # Observed line, in the colour of each zone (ADR 0020).
    line_col = {"within": c["ink"], "above": c["amber"], "below": c["red"]}
    if scene["stale"]:
        line_col = {k: c["ink2"] for k in line_col}
    runs = [[pts[0]]]
    for a, b in zip(pts, pts[1:]):
        if b[0] - a[0] > 10:
            runs.append([b]); continue
        runs[-1].append(b)
    for run in runs:
        for a, b in zip(run, run[1:]):
            za, zb = zone(a[1]), zone(b[1])
            if za == zb:
                segs = [(a, b, za)]
            else:
                edge = HIGH if "above" in (za, zb) else LOW
                f = (edge - a[1]) / (b[1] - a[1])
                mid = (a[0] + f * (b[0] - a[0]), edge)
                segs = [(a, mid, za), (mid, b, zb)]
            for p, q, z in segs:
                s.append(f'<line x1="{X(p[0]):.1f}" y1="{Y(p[1]):.1f}" x2="{X(q[0]):.1f}" y2="{Y(q[1]):.1f}" '
                         f'stroke="{line_col[z]}" stroke-width="2" stroke-linecap="round"/>')
    last = pts[-1]
    if not scene["stale"]:
        s.append(f'<circle cx="{X(last[0]):.1f}" cy="{Y(last[1]):.1f}" r="3" fill="{line_col[zone(last[1])]}"/>')
    # Loop forecast: dashed, one colour set by where it ends, end value labelled.
    fc = [(t, v) for t, v in scene["forecast"] if t <= NOW + future]
    if fc:
        col = line_col[zone(fc[-1][1])]
        d = " ".join(f"{'M' if i == 0 else 'L'}{X(t):.1f},{Y(v):.1f}" for i, (t, v) in enumerate(fc))
        s.append(f'<path d="{d}" fill="none" stroke="{col}" stroke-width="1.6" stroke-dasharray="3 3" stroke-linecap="round" opacity="0.9"/>')
        if labels:
            ex, ey = X(fc[-1][0]), Y(fc[-1][1])
            # Above the end point, or below it when the end is near the top of the plot.
            # Below the end when the line comes down to it, so the label never sits on the dashes.
            comes_down = max(v for _, v in fc) > fc[-1][1] + 0.2
            ly = ey + 14 if (comes_down or ey < y0 + 16) else ey - 6
            s.append(f'<text x="{ex:.1f}" y="{ly:.1f}" class="fend" fill="{col}" text-anchor="end">{fc[-1][1]:.1f}</text>')
    defs = (f'<defs><pattern id="hatch-{id(c)}" width="4" height="4" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">'
            f'<line x1="0" y1="0" x2="0" y2="4" stroke="{c["ink2"]}" stroke-width="0.8" opacity="0.55"/></pattern></defs>')
    return defs + "".join(s)


def ring(c, stale, arrow, age, size=38):
    """The open freshness ring from Live: gap centred at about 10 o'clock, wider and dashed when stale."""
    r = size / 2 - 3
    cx = cy = size / 2
    gap = 150 if stale else 48
    # Screen angles clockwise from 3 o'clock; the gap is centred at 215 degrees.
    a0 = math.radians(215 + gap / 2)
    a1 = math.radians(215 - gap / 2 + 360)
    x0, y0 = cx + r * math.cos(a0), cy + r * math.sin(a0)
    x1, y1 = cx + r * math.cos(a1), cy + r * math.sin(a1)
    large = 1 if (360 - gap) > 180 else 0
    style = 'stroke-width="2" stroke-dasharray="3 3.5"' if stale else 'stroke-width="3" stroke-linecap="round"'
    arc = f'<path d="M{x0:.2f} {y0:.2f} A{r} {r} 0 {large} 1 {x1:.2f} {y1:.2f}" fill="none" stroke="{c["accent"]}" {style}/>'
    if stale:
        inner = f'<text x="{cx}" y="{cy + 4}" class="ringage" fill="{c["ink"]}" text-anchor="middle">{age}</text>'
    else:
        inner = (f'<g transform="rotate({arrow} {cx} {cy})"><path d="M{cx-7} {cy} H{cx+6} M{cx+1.5} {cy-4.5} L{cx+6.5} {cy} '
                 f'L{cx+1.5} {cy+4.5}" stroke="{c["ink"]}" stroke-width="1.7" fill="none" stroke-linecap="round" '
                 f'stroke-linejoin="round"/></g>')
    return f'<svg width="{size}" height="{size}" viewBox="0 0 {size} {size}">{arc}{inner}</svg>'


def icon_warn(col):
    return (f'<svg width="11" height="11" viewBox="0 0 12 12"><path d="M6 1.2 L11.2 10.4 H0.8 Z" fill="none" stroke="{col}" '
            f'stroke-width="1.3" stroke-linejoin="round"/><path d="M6 4.6 V7.2" stroke="{col}" stroke-width="1.3" stroke-linecap="round"/>'
            f'<circle cx="6" cy="8.9" r="0.75" fill="{col}"/></svg>')


def icon_up(col):
    return (f'<svg width="10" height="11" viewBox="0 0 10 11"><path d="M1 1 H9 M5 10 V3.5 M2 6.2 L5 3.2 L8 6.2" stroke="{col}" '
            f'stroke-width="1.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/></svg>')


def reading_block(scene, c, small=False):
    numcls = "num small" if small else "num"
    struck = " struck" if scene["stale"] else ""
    numcol = c["ink2"] if scene["stale"] else c["ink"]
    head = (f'<div class="head"><div class="{numcls}{struck}" style="color:{numcol}">{scene["value"]}</div>'
            f'{ring(c, scene["stale"], scene["arrow"], scene["age"], size=36 if small else 38)}</div>')
    sub = f'<div class="sub" style="color:{c["ink2"]}">mmol/L' + (f' · {scene["delta"]}' if scene["delta"] and not small else '') + '</div>'
    if small and scene["delta"]:
        sub = f'<div class="sub" style="color:{c["ink2"]}">mmol/L</div>'
    return head + sub


def status_lines(scene, c, small=False):
    out = []
    if scene["stale"]:
        if small:
            out.append(f'<div class="st strong" style="color:{c["ink"]}">Stale · 9:08 PM</div>')
        else:
            out.append(f'<div class="st strong" style="color:{c["ink"]}">Stale</div>'
                       f'<div class="st" style="color:{c["ink2"]}">Measured 9:08 PM</div>')
    elif scene["status"] == "In range":
        out.append(f'<div class="st" style="color:{c["ink2"]}">In range · {scene["age"]}</div>')
    else:
        flag = f'<span class="st flag" style="color:{c["high"]};background:{c["highWash"]}">{icon_up(c["high"])} {scene["status"]}</span>'
        if small:
            out.append(f'<div class="st">{flag}<span style="color:{c["ink2"]}">{scene["age"].replace(" min ago", "m")}</span></div>')
        else:
            out.append(flag + f'<div class="st" style="color:{c["ink2"]}">{scene["age"]}</div>')
    # Insulin on board on every widget (owner, 2026-12-26): what Dexcom Follow cannot show. Reported by Loop,
    # so it carries the age of Loop's last cycle; when Loop has not cycled, the whole line turns ochre with a warning.
    if scene["loopWarn"]:
        out.append(f'<div class="st iob warn" style="color:{c["high"]}">{icon_warn(c["high"])} IOB {scene["iob"]} · Loop {scene["loopAge"]}</div>')
    else:
        out.append(f'<div class="st iob" style="color:{c["ink2"]}">IOB <b style="color:{c["ink"]}">{scene["iob"]}</b>'
                   f'<span>· Loop {scene["loopAge"]}</span></div>')
    return "".join(out)


def medium(scene_key, theme, name):
    sc, c = SCENES[scene_key], T[theme]
    svg = chart(sc, c, 0, 6, 186, 118, mono=(theme == "glass"))
    cls = "widget medium glass" if theme == "glass" else "widget medium"
    bg = "" if theme == "glass" else f"background:{c['ground']}"
    return (f'<div class="{cls}" id="{name}" style="{bg}"><div class="col">{reading_block(sc, c)}'
            f'<div class="grow"></div>{status_lines(sc, c)}</div>'
            f'<svg class="chart" width="186" height="140" viewBox="0 0 186 140">{svg}</svg></div>')


def small(scene_key, theme, name):
    sc, c = SCENES[scene_key], T[theme]
    svg = chart(sc, c, 0, 2, 138, 34, past=60, future=30, ymin=2.8, ymax=12.4, labels=False, edge_labels=False,
                mono=(theme == "glass"))
    bg = "" if theme == "glass" else f"background:{c['ground']}"
    return (f'<div class="widget smallw" id="{name}" style="{bg}">{reading_block(sc, c, small=True)}'
            f'<svg class="spark" width="138" height="38" viewBox="0 0 138 38">{svg}</svg>'
            f'{status_lines(sc, c, small=True)}</div>')


CSS = """
* { box-sizing: border-box; margin: 0; }
body { font-family: Inter, sans-serif; -webkit-font-smoothing: antialiased; font-feature-settings: "tnum"; }
.wall { padding: 36px; display: grid; gap: 28px; justify-items: start;
  background: radial-gradient(120% 90% at 20% 10%, #6b6f72 0%, #3a3d40 45%, #1d1f21 100%); }
.wall.lightwall { background: radial-gradient(120% 90% at 20% 10%, #f4f1ea 0%, #d9d7d0 50%, #b9bbb6 100%); }
.row { display: flex; gap: 22px; align-items: flex-start; }
.cap { font: 600 11px Inter; letter-spacing: .08em; text-transform: uppercase; color: rgba(255,255,255,.78); margin: 0 0 8px 4px; }
.lightwall .cap { color: rgba(0,0,0,.6); }
.widget { border-radius: 22px; padding: 16px; overflow: hidden; position: relative; }
.medium { width: 364px; height: 170px; display: flex; gap: 14px; }
.smallw { width: 170px; height: 170px; display: flex; flex-direction: column; }
.glass { background: rgba(255,255,255,0.10); backdrop-filter: blur(24px) saturate(140%);
  box-shadow: inset 0 0 0 0.5px rgba(255,255,255,0.35); }
.col { width: 132px; display: flex; flex-direction: column; flex: none; }
.grow { flex: 1; }
.head svg { flex: none; }
.head { display: flex; align-items: center; justify-content: space-between; gap: 4px; }
.num { font-family: 'Inter Display', Inter; font-weight: 200; font-size: 48px; white-space: nowrap; line-height: .9; letter-spacing: -0.045em; }
.num.small { font-size: 44px; }
.num.struck { text-decoration: line-through; text-decoration-thickness: 1.5px; }
.sub { font-size: 11.5px; margin-top: 5px; letter-spacing: .005em; }
.st { font-size: 11.5px; line-height: 1.45; display: flex; align-items: center; gap: 4px; white-space: nowrap; }
.st.strong, .st.warn { font-weight: 600; }
.st svg { flex: none; }
.st.iob { font-size: 12.5px; margin-top: 2px; }
.st.iob b { font-weight: 600; font-size: 13.5px; }
.st.flag { font-weight: 600; padding: 1px 6px 1px 4px; border-radius: 4px; align-self: flex-start; margin-bottom: 2px; display: inline-flex; }
.chart { flex: none; margin-top: -2px; overflow: visible; }
.spark { margin: 8px 0 6px; overflow: visible; }
.edge, .tick { font: 500 10px Inter; font-feature-settings: "tnum"; }
.tick.now { font-weight: 600; }
.plate { font: 600 7.5px Inter; letter-spacing: .08em; }
.fend { font: 600 10px Inter; font-feature-settings: "tnum"; }
.ringage { font: 600 10px Inter; letter-spacing: -0.02em; font-feature-settings: "tnum"; }
"""


def page(body, light=False):
    return (f'<!doctype html><meta charset="utf-8"><style>{CSS}</style>'
            f'<div class="wall{" lightwall" if light else ""}">{body}</div>')


def block(cap, html):
    return f'<div><div class="cap">{cap}</div>{html}</div>'


dark = "".join([
    block("1 · Medium, in range, dark", medium("in-range", "dark", "m-dark")),
    block("2 · Medium, above range", medium("above", "dark", "m-above")),
    block("3 · Medium, stale reading, Loop not cycling", medium("stale", "dark", "m-stale")),
    block("4 · Medium, iOS Clear / Tinted Home Screen", medium("in-range", "glass", "m-glass")),
    block("5 · Small, dark", f'<div class="row">{small("in-range", "dark", "s-dark")}{small("above", "dark", "s-above")}'
                             f'{small("stale", "dark", "s-stale")}{small("in-range", "glass", "s-glass")}</div>'),
])
light = "".join([
    block("6 · Medium, in range, light", medium("in-range", "light", "m-light")),
    block("7 · Medium, above range, light", medium("above", "light", "m-light-above")),
    block("8 · Small, light", f'<div class="row">{small("in-range", "light", "s-light")}{small("stale", "light", "s-light-stale")}</div>'),
])
(OUT / "dark.html").write_text(page(dark))
(OUT / "light.html").write_text(page(light, light=True))
print("wrote", OUT / "dark.html", OUT / "light.html")
