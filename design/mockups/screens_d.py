"""Inspect and around the app: Disk Map, Protection, menu bar, Settings, first run, identity."""
from kit import *  # noqa: F401,F403
import kit
from screens_a import overview_ready
from screens_b import summary, phead, note_block, rule, filt
from screens_c import setrow


# ------------------------------------------------------------------ Disk Map
# A node is (name, size GB, state) or (name, [children]).
HOME = [
    ("Projects", [
        ("atlas", [("atlas", 27.6, "keep"), ("target", 16.7, "review"), ("node_modules", 14.0, "review")]),
        ("harbor-api", [("harbor-api", 22.0, "keep"), ("target", 22.9, "safe")]),
        ("rowing-trainer", [("rowing-trainer", 21.6, "keep"), ("node_modules", 15.6, "safe")]),
        ("seat-planner", [("seat-planner", 19.0, "keep"), ("build", 10.6, "review")]),
        ("fieldkit", [("fieldkit", 12.1, "keep"), ("node_modules", 6.8, "safe"), (".venv", 4.5, "safe")]),
        ("ledger-sync", [("ledger-sync", 13.5, "keep"), (".venv", 5.3, "review")]),
        ("tidewater", 14.1, "keep"),
        ("smaller", [("34 smaller", 17.5, "keep"), ("build", 7.8, "safe")]),
    ]),
    ("Library", [
        ("Developer", [
            ("Old simulators", 28.9, "safe"), ("Simulators", 17.3, "keep"), ("DerivedData", 7.4, "safe"),
            ("Old device support", 6.4, "safe"), ("Device support", 6.4, "keep"),
        ]),
        ("Application Support", 28.7, "keep"),
        ("Caches", 22.3, "safe"),
        ("Containers", 14.2, "keep"),
        ("Logs", 8.4, "safe"),
        ("Mail", 6.1, "keep"),
        ("", 2.8, "keep"),
    ]),
    (".colima", [("Running profiles", 45.9, "keep"), ("Stopped profiles", 15.9, "review")]),
    ("Movies", [("", 39.2, "keep"), ("Old recordings", 9.1, "review")]),
    ("Documents", [("", 39.6, "keep"), ("", 2.1, "review")]),
    ("Pictures", 38.2, "keep"),
    (".gradle", [("caches", 25.8, "safe"), ("", 0.6, "keep")]),
    ("Downloads", [("", 13.7, "keep"), ("Old installers", 11.2, "review")]),
    (".android", 16.2, "keep"),
    ("Music", 14.6, "keep"),
    (".cache", [("uv", 9.4, "safe"), ("", 1.6, "review"), ("", 1.3, "keep")]),
    (".claude", [("", 8.4, "review"), ("", 1.2, "safe")]),
    ("20 smaller items", [("", 2.2, "keep"), ("", 5.5, "review"), ("", 0.7, "safe")]),
    ("Desktop", 3.9, "keep"),
]


def nsize(n):
    return n[1] if len(n) == 3 else sum(nsize(c) for c in n[1])


def nsums(n, acc=None):
    acc = acc if acc is not None else {"keep": 0.0, "review": 0.0, "safe": 0.0}
    if len(n) == 3:
        acc[n[2]] += n[1]
    else:
        for c in n[1]:
            nsums(c, acc)
    return acc


def squarify(items, x, y, w, h):
    """items: (value, payload), largest first. Returns (payload, x, y, w, h)."""
    total = sum(v for v, _ in items)
    out = []
    if total <= 0 or w <= 0 or h <= 0:
        return out
    k = w * h / total
    areas = [(v * k, p) for v, p in items]

    def worst(row, side):
        s = sum(a for a, _ in row)
        hi, lo = max(a for a, _ in row), min(a for a, _ in row)
        return max(side * side * hi / (s * s), s * s / (side * side * lo))

    def place(row, x, y, w, h):
        s = sum(a for a, _ in row)
        if w >= h:
            cw = s / h
            cy = y
            for a, p in row:
                ch = a / cw
                out.append((p, x, cy, cw, ch))
                cy += ch
            return x + cw, y, w - cw, h
        ch = s / w
        cx = x
        for a, p in row:
            cw = a / ch
            out.append((p, cx, y, cw, ch))
            cx += cw
        return x, y + ch, w, h - ch

    row, i = [], 0
    while i < len(areas):
        side = min(w, h)
        if not row or worst(row + [areas[i]], side) <= worst(row, side):
            row.append(areas[i])
            i += 1
        else:
            x, y, w, h = place(row, x, y, w, h)
            row = []
    if row:
        place(row, x, y, w, h)
    return out


def _leaf(name, size, state, x, y, w, h, r=4):
    if w < 1.5 or h < 1.5:
        return ""
    if state == "safe":
        look, sub = f"background:{T['mark']};color:{T['accentInk']}", T["accentInk"]
    elif state == "review":
        look, sub = f"background:{T['accentSoft']};box-shadow:inset 0 0 0 1.4px {T['mark']};color:{T['ink']}", T["ink2"]
    else:
        look, sub = f"background:{T['keep']};color:{T['ink']}", T["ink2"]
    label = ""
    if name and w >= 50 and h >= 21:
        label = f'<div style="padding:3px 6px 0;font-size:11px;line-height:15px;font-weight:500;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{name}</div>'
        if h >= 38:
            label += f'<div style="padding:0 6px;font-size:11px;line-height:14px;color:{sub};font-variant-numeric:tabular-nums;white-space:nowrap;overflow:hidden">{size:.1f} GB</div>'
    return (
        f'<div style="position:absolute;left:{x:.1f}px;top:{y:.1f}px;width:{w:.1f}px;height:{h:.1f}px;border-radius:{r}px;overflow:hidden;{look}">{label}</div>'
    )


def _lay(children, x, y, w, h, out, fallback=None, selected=None):
    items = sorted(((nsize(c), c) for c in children), key=lambda t: -t[0])
    used = False
    for node, cx, cy, cw, ch in squarify(items, x, y, w, h):
        if len(node) == 3:
            name = node[0]
            if fallback and not used:
                name, used = fallback, True
            out.append(_leaf(name, node[1], node[2], cx + 1, cy + 1, cw - 2, ch - 2))
        else:
            _lay(node[1], cx + 1, cy + 1, cw - 2, ch - 2, out)
            if node[0] == selected:
                out.append(
                    f'<div aria-hidden="true" style="position:absolute;left:{cx - 1:.1f}px;top:{cy - 1:.1f}px;width:{cw + 2:.1f}px;height:{ch + 2:.1f}px;'
                    f'border-radius:8px;border:2px solid {T["ink"]};box-shadow:0 0 0 3px rgba(255,255,255,0.12);pointer-events:none"></div>'
                )


def disk_treemap(nodes, w, h, selected=None, label="Disk map"):
    out = []
    items = sorted(((nsize(n), n) for n in nodes), key=lambda t: -t[0])
    for node, x, y, ww, hh in squarify(items, 0, 0, w, h):
        gx, gy, gw, gh = x + 2, y + 2, ww - 4, hh - 4
        if len(node) == 3:
            out.append(_leaf(node[0], node[1], node[2], gx, gy, gw, gh, r=7))
            continue
        out.append(
            f'<div style="position:absolute;left:{gx:.1f}px;top:{gy:.1f}px;width:{gw:.1f}px;height:{gh:.1f}px;border-radius:8px;background:{T["well"]}"></div>'
        )
        if gw >= 84 and gh >= 58:
            out.append(
                f'<div style="position:absolute;left:{gx:.1f}px;top:{gy:.1f}px;width:{gw:.1f}px;height:23px;padding:0 8px;display:flex;align-items:center;'
                f'justify-content:space-between;gap:8px;font-size:11.5px;white-space:nowrap;overflow:hidden">'
                f'<span style="font-weight:600;color:{T["ink2"]};overflow:hidden;text-overflow:ellipsis">{node[0]}</span>'
                + (f'<span style="color:{T["ink3"]};font-variant-numeric:tabular-nums">{nsize(node):.1f} GB</span>' if gw >= 124 else "") + "</div>"
            )
            _lay(node[1], gx + 2, gy + 22, gw - 4, gh - 24, out, selected=selected)
        else:
            _lay(node[1], gx + 1, gy + 1, gw - 2, gh - 2, out, fallback=node[0], selected=selected)
    return (
        f'<div role="img" aria-label="{label}" style="position:relative;width:{w}px;height:{h}px;flex-shrink:0">{"".join(out)}</div>'
    )


def maprow(node, maxv, selected=False):
    total = nsize(node)
    s = nsums(node)
    bg = f"background:{T['panel2']};" if selected else ""
    segs = "".join(
        f'<span style="flex:{v:.1f} 1 0;min-width:2px;background:{c};border-radius:2px"></span>'
        for v, c in ((s["keep"], T["keep2"]), (s["review"], T["accentLine"]), (s["safe"], T["mark"])) if v > 0
    )
    return (
        f'<div class="row" style="{bg}display:flex;flex-direction:column;justify-content:center;gap:6px;height:38px;padding:0 12px;border-radius:8px">'
        f'<div style="display:flex;align-items:baseline;justify-content:space-between;gap:10px"><span style="font-weight:500;white-space:nowrap">{node[0]}</span>'
        f'<span style="font-size:12px;color:{T["ink2"]};font-variant-numeric:tabular-nums;white-space:nowrap">{total:.1f} GB</span></div>'
        f'<div aria-hidden="true" style="display:flex;gap:2px;height:4px;width:{max(total / maxv * 100, 3):.1f}%">{segs}</div></div>'
    )


def disk_map():
    total = sum(nsize(n) for n in HOME)
    nodes = sorted(HOME, key=lambda n: -nsize(n))
    crumb = (
        f'<div style="display:flex;align-items:center;gap:6px;font-size:12.5px;white-space:nowrap">'
        f'<button class="btn" type="button" style="display:inline-flex;align-items:center;gap:7px;color:{T["ink2"]}">{icon("drive", 15)}Macintosh HD</button>'
        f'<span style="color:{T["ink3"]};display:flex">{icon("chev", 12, sw=1.9)}</span>'
        f'<span style="font-weight:600">Home</span></div>'
    )
    keys = "".join(
        f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{T["ink2"]};white-space:nowrap">{swatch(k, 10)}{n}</span>'
        for k, n in (("keep", "Keep"), ("review", "Worth a look"), ("safe", "Safe to clear"))
    )
    head = f'<div style="display:flex;align-items:center;gap:16px;height:46px;padding:0 14px;flex-shrink:0">{crumb}<div style="flex-grow:1"></div>{keys}</div>'
    tm = disk_treemap(
        HOME, 630, 564, selected="Developer",
        label="Treemap of the home folder. Projects is the largest block at 251.6 GB, then Library at 148.9 GB. The Developer folder inside Library is selected.",
    )
    left = panel(head + f'<div style="padding:0 12px 12px">{tm}</div>', extra="display:flex;flex-direction:column;min-height:0;overflow:hidden")
    rows = "".join(maprow(n, nsize(nodes[0]), n[0] == "Library") for n in nodes)
    right = panel(
        phead("Home", f"{len(nodes)} items", sub="Largest first")
        + f'<div style="display:flex;flex-direction:column;gap:2px;padding:0 6px 8px">{rows}</div>',
        extra="display:flex;flex-direction:column;min-height:0;overflow:hidden",
    )
    sel = (
        f'{mono("~/Library/Developer", T["ink"], 12)}<span style="margin-left:10px">66.4 GB in 3 folders. 42.7 GB of it is safe to clear.</span>'
    )
    body = (
        summary(f"{total:.1f} GB", "in your home folder, 88% of what is on Macintosh HD. Each block is a folder, sized by what it holds.")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:14px;flex-grow:1;min-height:0">{left}{right}</div>'
        + footer_bar(sel, btn("Reveal", "glass", "reveal", size="l") + btn("Open in Developer", "primary", size="l", href="Developer.dc.html"))
    )
    tools = filt("Macintosh HD") + btn("Rescan", "glass", "refresh", href="Scanning.dc.html")
    return window("map", "Disk Map", body, tools)


# ------------------------------------------------------------------ Protection
def two(name, detail):
    return (
        f'<div style="display:flex;flex-direction:column;gap:1px;min-width:0">{clip(name, T["ink"], 12.5, 500)}'
        f'{clip(detail, T["ink3"], 11.5)}</div>'
    )


def statrow(ico, name, right, first=False, href=None, opens=False):
    top = "" if first else f"border-top:1px solid {T['line']};"
    tail = f'<span style="color:{T["ink3"]};display:flex">{icon("chev", 13)}</span>' if (href or opens) else ""
    inner = (
        f'<span style="color:{T["ink3"]};display:flex">{icon(ico, 16)}</span>'
        f'<span style="flex-grow:1;font-weight:500;white-space:nowrap;text-align:left">{name}</span>{right}{tail}'
    )
    st = f"{top}display:flex;align-items:center;gap:11px;height:40px;padding:0 12px 0 14px"
    if href:
        return f'<a class="row" href="{href}" style="{st}">{inner}</a>'
    if opens:
        return f'<button class="row" type="button" style="{st};width:100%">{inner}</button>'
    return f'<div class="row" style="{st}">{inner}</div>'


def count(text):
    return f'<span style="font-size:12px;color:{T["ink2"]};font-variant-numeric:tabular-nums;white-space:nowrap">{text}</span>'


def linkrow(title, text, right, href):
    return (
        f'<a class="row" href="{href}" style="border-top:1px solid {T["line"]};display:flex;align-items:center;gap:12px;min-height:52px;padding:8px 12px 8px 14px">'
        f'<div style="flex-grow:1;min-width:0"><div style="font-weight:500">{title}</div><div style="font-size:12px;color:{T["ink3"]}">{text}</div></div>'
        f'{right}<span style="color:{T["ink3"]};display:flex">{icon("chev", 13)}</span></a>'
    )


def protection():
    col = "display:flex;flex-direction:column"
    ok = lambda t: pill(t, "accent", "check")
    checkup = panel(
        phead("Security check", "1 minute ago", "shieldcheck", tone="accent")
        + setrow(False, "XProtect rules", "Apple&rsquo;s built-in malware rules, last updated 16 Dec", ok("Up to date"))
        + setrow(False, "XProtect Remediator", "Apple&rsquo;s background scan ran today at 03:12 and found nothing", ok("Clear"))
        + setrow(False, "App signatures", "61 apps notarised or from the App Store, 3 signed by their developer", ok("Valid"))
        + linkrow("Startup items", "13 signed. 1 unsigned script was added on 12 Dec", pill("Look", "amber"), "Startup.dc.html"),
        extra=col,
    )
    traces = [
        ("Safari", "History, cookies, website data", "1,204 sites", "212 MB"),
        ("Google Chrome", "History, cookies, download list", "2,871 sites", "388 MB"),
        ("Recent items", "Finder, Dock and Open Recent menus", "214 entries", ""),
        ("Wi-Fi networks", "19 have not been joined this year", "23 saved", ""),
    ]
    rows = [
        ([check("off", f"Clear {n}"), two(n, d), count(h), count(s)], False)
        for n, d, h, s in traces
    ]
    tbl = table([("", 6, "left"), ("Trace", 50, "left"), ("Holds", 24, "left"), ("Size", 20, "right")], rows, 44, rowhead=1)
    privacy = panel(
        phead("Privacy traces", "Nothing selected", "eye") + f'<div style="padding:0 4px 4px">{tbl}</div>',
        extra=col,
    )
    on = pill("On", "accent", "check")
    system = panel(
        phead("macOS protections", "4 of 5 on", "lock")
        + statrow("check", "Gatekeeper", on)
        + statrow("check", "System Integrity Protection", on)
        + statrow("check", "FileVault", on)
        + statrow("check", "Security updates", on)
        + statrow("warn", "Firewall", pill("Off", "amber"), opens=True),
        extra=col,
    )
    deep = panel(
        phead("Deep scan", "ClamAV", "search")
        + f'<p style="padding:0 14px 12px;font-size:12.5px;line-height:1.45;color:{T["ink2"]};text-wrap:pretty">Reads every file in the places you pick, using open-source signatures updated today. '
        f'Last run on 23 Dec: 412,880 files in 11 minutes, nothing found.</p>'
        + statrow("folder", "Places to scan", count("4 folders"), opens=True)
        + statrow("globe", "VirusTotal lookups", pill("Off"), opens=True)
        + f'<div style="padding:12px 14px 14px;border-top:1px solid {T["line"]};display:flex">{btn("Scan Now", "glass", "play", grow=True)}</div>',
        extra=col,
    )
    body = (
        summary("No known malware", "in 64 apps and 14 startup items. One unsigned startup script is worth a look.")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1fr) 340px;gap:14px;flex-grow:1;min-height:0;align-content:start">'
        + f'<div style="{col};gap:14px;min-width:0">{checkup}{privacy}</div><div style="{col};gap:14px;min-width:0">{system}{deep}</div></div>'
        + footer_bar("Sauber checks when you ask and on a schedule. Blocking in real time stays with macOS, which already does it.", "")
    )
    return window("protect", "Protection", body, "")


# ------------------------------------------------------------------ identity pieces
def appmark(size=64, uid="am", n=5):
    """App icon: a graphite tile grid with one diagonal wiped clean."""
    pad = size * 0.175
    gap = size * (0.034 if n == 5 else 0.05)
    t = (size - 2 * pad - (n - 1) * gap) / n
    r = t * 0.26
    tiles = []
    for row in range(n):
        for c in range(n):
            d = row + c
            fill = "#56606A" if d < n - 1 else "#3EDDB8" if d == n - 1 else "rgba(255,255,255,0.10)"
            tiles.append(f'<rect x="{pad + c * (t + gap):.2f}" y="{pad + row * (t + gap):.2f}" width="{t:.2f}" height="{t:.2f}" rx="{r:.2f}" fill="{fill}"/>')
    return (
        f'<svg role="img" aria-label="Sauber app icon" width="{size}" height="{size}" viewBox="0 0 {size} {size}" style="display:block;flex-shrink:0">'
        f'<defs><linearGradient id="{uid}-g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2B3036"/><stop offset="1" stop-color="#131517"/></linearGradient></defs>'
        f'<rect width="{size}" height="{size}" rx="{size * 0.225:.2f}" fill="url(#{uid}-g)"/>'
        f'<rect x="0.5" y="0.5" width="{size - 1}" height="{size - 1}" rx="{size * 0.225 - 0.5:.2f}" fill="none" stroke="rgba(255,255,255,0.12)"/>'
        f'{"".join(tiles)}</svg>'
    )


def glyph(size=16, color="currentColor", label=None):
    """Menu bar glyph: the tile grid with a cleared corner."""
    gap = size * 0.09
    t = (size - 2 * gap) / 3
    tiles = "".join(
        f'<rect x="{c * (t + gap):.2f}" y="{row * (t + gap):.2f}" width="{t:.2f}" height="{t:.2f}" rx="{t * 0.26:.2f}" fill="{color}" opacity="{1 if row + c <= 2 else 0.32}"/>'
        for row in range(3) for c in range(3)
    )
    a11y = f'role="img" aria-label="{label}"' if label else 'aria-hidden="true"'
    return f'<svg {a11y} width="{size}" height="{size}" viewBox="0 0 {size} {size}" style="display:block;flex-shrink:0">{tiles}</svg>'


def base_style(w, h, bg=None):
    return (
        f"position:relative;width:{w}px;height:{h}px;box-sizing:border-box;overflow:hidden;background:{bg or T['bg']};color:{T['ink']};"
        f"font-family:{FONT};font-size:13px;line-height:1.35;-webkit-font-smoothing:antialiased;color-scheme:{T['scheme']}"
    )


# ------------------------------------------------------------------ menu bar
MENU_W, MENU_H = 440, 658


def menubar():
    bar_item = lambda inner, on=False: (
        f'<span style="display:inline-flex;align-items:center;height:22px;padding:0 7px;border-radius:6px;'
        + (f"background:rgba(255,255,255,0.16);" if on else "")
        + f'color:{T["ink"]}">{inner}</span>'
    )
    bar = (
        f'<div aria-hidden="true" style="height:30px;display:flex;align-items:center;justify-content:flex-end;gap:4px;padding:0 10px;'
        f'background:rgba(255,255,255,0.06);border-bottom:1px solid rgba(255,255,255,0.06);font-size:12.5px;font-weight:500">'
        f'{bar_item(icon("net", 15))}{bar_item(icon("search", 15))}{bar_item(glyph(14, T["ink"]), True)}{bar_item(icon("sliders", 15))}'
        f'<span style="padding:0 6px;font-variant-numeric:tabular-nums">Fri 25 Dec&ensp;09:42</span></div>'
    )
    tiles = tilemap(
        "mb", [(98, "keep"), (25, "review"), (37, "safe"), (39, "free")], rows=7, pitch=10.6, tile=8.4, rx=2.2, sw=1.2,
        label="Disk map of Macintosh HD, 1 tile is 5 GB: 491 GB to keep, 126 GB worth a look, 183 GB safe to clear, 195 GB free",
    )
    head = (
        f'<div style="display:flex;align-items:center;gap:10px">{appmark(30, "mbi")}'
        f'<div style="flex-grow:1;min-width:0"><div style="font-size:13.5px;font-weight:600">Macintosh HD</div>'
        f'<div style="font-size:12px;color:{T["ink2"]};font-variant-numeric:tabular-nums">194.8 GB free of 994.7 GB</div></div>'
        f"</div>"
    )
    key = (
        f'<div style="display:flex;justify-content:space-between;font-size:11.5px;color:{T["ink3"]};margin-top:-6px">'
        f"<span>Scanned 1 minute ago</span><span>1 tile = 5 GB</span></div>"
    )
    result = (
        f'<div style="display:flex;align-items:center;gap:10px"><div style="flex-grow:1;min-width:0">'
        f'<div style="font-size:22px;font-weight:600;letter-spacing:-0.025em;font-variant-numeric:tabular-nums;line-height:1.15">183.3 GB</div>'
        f'<div style="font-size:12px;color:{T["ink2"]}">safe to clear</div></div>'
        f'{btn("Review", "glass", href="Main.dc.html")}{btn("Clean", "primary", href="Done.dc.html")}</div>'
    )

    def cell(label, value, detail, pct):
        return (
            f'<div style="display:flex;flex-direction:column;gap:3px;min-width:0"><span style="font-size:11.5px;color:{T["ink3"]}">{label}</span>'
            f'<span style="font-size:15px;font-weight:600;font-variant-numeric:tabular-nums;white-space:nowrap">{value}</span>'
            f'<span aria-hidden="true" style="height:3px;border-radius:2px;background:{T["free"]};overflow:hidden"><span style="display:block;width:{pct}%;height:3px;border-radius:2px;background:{T["keep3"]}"></span></span>'
            f'<span style="font-size:11.5px;color:{T["ink3"]};white-space:nowrap">{detail}</span></div>'
        )

    live = (
        f'<div style="display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px">'
        f'{cell("Processor", "12%", "88% idle", 12)}{cell("Memory", "39 GB", "of 64 GB", 61)}{cell("Network", "2.4 MB/s", "down, 0.3 up", 30)}</div>'
    )

    def notice(ico, tone, title, detail, action):
        return (
            f'<div style="display:flex;align-items:center;gap:11px;min-height:44px">{icontile(ico, 30, tone)}'
            f'<div style="flex-grow:1;min-width:0"><div style="font-weight:500">{title}</div>{clip(detail, T["ink3"], 11.5)}</div>{action}</div>'
        )

    notices = (
        notice("power", "amber", "2 new startup items", "backup-sync, Seat Planner Helper", btn("Look", "glass", size="s", href="Startup.dc.html"))
        + notice("trash", "neutral", "Trash holds 0.5 GB", "37 items, oldest from October", btn("Empty", "glass", size="s"))
        + notice("download", "accent", "Sauber 1.5.0 is available", "Released 23 Dec, 18 MB", btn("Update&hellip;", "glass", size="s", href="Updates.dc.html"))
    )
    line = f'<div aria-hidden="true" style="height:1px;background:{T["line"]}"></div>'
    foot = (
        f'<div style="display:flex;align-items:center;gap:8px">{btn("Scan Now", "glass", "refresh", href="Scanning.dc.html")}<div style="flex-grow:1"></div>'
        f'{btn("Open Sauber", "ghost", href="Main.dc.html")}{iconbtn("gear", "Settings", 30, "Settings.dc.html")}</div>'
    )
    pop = (
        f'<section aria-label="Sauber menu" style="position:absolute;top:38px;right:12px;width:344px;padding:16px;border-radius:18px;display:flex;flex-direction:column;gap:14px;'
        f'background:rgba(27,30,34,0.9);backdrop-filter:blur(30px);-webkit-backdrop-filter:blur(30px);border:1px solid rgba(255,255,255,0.13);'
        f'box-shadow:0 26px 60px rgba(0,0,0,0.55)">{head}{tiles}{key}{result}{line}{live}{line}{notices}{line}{foot}</section>'
    )
    return f'<div style="{base_style(MENU_W, MENU_H, "linear-gradient(165deg,#262B31 0%,#14171A 45%,#0C0D0F 100%)")}">{bar}{pop}</div>'


# ------------------------------------------------------------------ Settings
SET_W, SET_H = 780, 664
SET_TABS = [
    ("General", "gear", "Settings.dc.html"), ("Scanning", "search", None), ("Developer", "code", None), ("Schedule", "cal", None),
    ("Menu Bar", "screen", None), ("Exclusions", "filter", None), ("Updates", "download", "Updates.dc.html"),
]


def settings_top(active):
    def tab(name, ico, href):
        on = name == active
        st = (
            f"display:flex;flex-direction:column;align-items:center;justify-content:center;gap:4px;width:78px;height:52px;border-radius:12px;"
            f"font-size:11.5px;font-weight:500;color:{T['ink'] if on else T['ink2']}" + (f";background:{T['glassOn']}" if on else "")
        )
        inner = icon(ico, 19, T["accentText"] if on else T["ink3"]) + name
        if href and not on:
            return f'<a class="btn" href="{href}" style="{st}">{inner}</a>'
        cur = ' aria-current="true"' if on else ""
        return f'<button class="btn" type="button"{cur} style="{st}">{inner}</button>'

    tabbar = "".join(tab(*t) for t in SET_TABS)
    return (
        f'<header style="position:relative;height:92px;display:flex;align-items:center;justify-content:center;flex-shrink:0">'
        f'<div style="position:absolute;left:8px;top:0">{traffic()}</div>'
        f'<div role="group" aria-label="Settings sections" style="display:flex;gap:2px;padding:4px;border-radius:16px;background:{T["glass"]};border:1px solid {T["glassLine"]}">{tabbar}</div></header>'
    )


def set_group(title, rows, right="", foot=""):
    r = f'<span style="font-size:12px;color:{T["ink3"]};font-variant-numeric:tabular-nums">{right}</span>' if right else ""
    note = f'<p style="font-size:12px;color:{T["ink3"]};padding:0 4px">{foot}</p>' if foot else ""
    return (
        f'<div style="display:flex;flex-direction:column;gap:8px"><div style="display:flex;align-items:baseline;justify-content:space-between;padding:0 4px">'
        f'<h2 style="font-size:12px;font-weight:600;color:{T["ink3"]}">{title}</h2>{r}</div>{panel(rows)}{note}</div>'
    )


def set_page(active, form):
    return (
        f'<div style="{base_style(SET_W, SET_H)};display:flex;flex-direction:column">{settings_top(active)}'
        f'<div style="width:580px;margin:0 auto;display:flex;flex-direction:column;gap:18px;padding:6px 0 0">{form}</div></div>'
    )


def settings():
    fixed = f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12.5px;color:{T["ink2"]};white-space:nowrap">{icon("lock", 14)}Move to Trash</span>'
    access = set_group("Access", (
        setrow(True, "Full Disk Access", "Lets a scan see Mail, Safari and other apps' data", pill("Granted", "accent", "check") + btn("Open Settings", "glass", size="s"))
        + setrow(False, "Helper tool", "Runs the few maintenance tasks that need your password", pill("Installed", "accent", "check") + btn("Remove", "glass", size="s"))
    ))
    cleaning = set_group("Cleaning", (
        setrow(True, "Your own files", "Documents, downloads, media and duplicate copies", fixed)
        + setrow(False, "Caches and build folders", "Anything an app or a build rebuilds on its own", filt("Delete right away"))
        + setrow(False, "Keep the cleaning log for", "Every path removed, with its size", filt("30 days"))
    ))
    look = set_group("Window", (
        setrow(True, "Appearance", "", seg([("Match system", None, True, None), ("Light", None, False, None), ("Dark", None, False, None)], "Appearance"))
        + setrow(False, "Show sizes as", "", filt("Decimal, as Finder does"))
        + setrow(False, "Open Sauber at login", "", switch(False, "Open Sauber at login"))
    ))
    return set_page("General", access + cleaning + look)


# ------------------------------------------------------------------ Settings: Updates
def updates(state="available"):
    """Settings, Updates tab. state: available, installing or done."""
    cur, new = "1.4.2", "1.5.0"
    passed = (
        f'<span style="display:inline-flex;align-items:center;gap:5px;font-size:12px;font-weight:500;color:{T["accentText"]};white-space:nowrap;flex-shrink:0">'
        f'{icon("check", 13, sw=2.2)}Passed</span>'
    )
    running = f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{T["ink2"]};white-space:nowrap;flex-shrink:0">{spinner(14)}Checking</span>'
    bar = ""
    if state == "available":
        title, sub = f"Sauber {cur}", f"Sauber {new} is available."
        actions = btn("Check Now", "glass") + btn("Install and Restart", "primary", href="UpdateInstalling.dc.html")
        marks, chk_title, chk_right = ["", "", "", ""], "Checked before it installs", ""
        chk_foot, checked = "If a check fails, nothing is installed and this version keeps running.", "Last checked today at 09:41"
    elif state == "installing":
        title, sub = f"Installing Sauber {new}", "Sauber reopens by itself when this is done."
        actions = f'<span role="status" style="font-size:12.5px;color:{T["ink2"]};white-space:nowrap;font-variant-numeric:tabular-nums">3 of 4 checks passed</span>'
        marks, chk_title, chk_right = [passed, passed, passed, running], "Checking the download", "18 MB downloaded"
        chk_foot, checked = "If a check fails, nothing is installed and this version keeps running.", "Last checked today at 09:41"
        bar = (
            f'<div role="progressbar" aria-label="Installing Sauber {new}" aria-valuemin="0" aria-valuemax="100" aria-valuenow="80" style="height:3px;background:{T["free"]}">'
            f'<span style="display:block;width:80%;height:3px;border-radius:0 2px 2px 0;background:{T["mark"]}"></span></div>'
        )
    else:
        title, sub = f"Sauber {new}", f"This is the newest version. Updated today at 09:44 from {cur}."
        actions = btn("Check Now", "glass")
        marks, chk_title, chk_right = [passed] * 4, "Checked before it was installed", "Today at 09:44"
        chk_foot, checked = "Full Disk Access and the helper tool carried over to this version.", "Last checked today at 09:44"

    head = (
        f'<div style="display:flex;align-items:center;gap:14px;padding:14px">{appmark(44, "upd")}'
        f'<div style="flex-grow:1;min-width:0"><div style="font-size:15px;font-weight:600;letter-spacing:-0.01em">{title}</div>'
        f'<div style="font-size:12.5px;color:{T["ink2"]}">{sub}</div></div>'
        f'<div style="display:flex;align-items:center;gap:8px;flex-shrink:0">{actions}</div></div>'
    )

    def note(text):
        return (
            f'<li style="display:flex;align-items:baseline;gap:10px"><span aria-hidden="true" style="width:5px;height:5px;border-radius:3px;background:{T["mark"]};'
            f'flex-shrink:0;transform:translateY(-2px)"></span><span>{text}</span></li>'
        )

    notes = (
        f'<div style="{"" if bar else "border-top:1px solid " + T["line"] + ";"}padding:12px 14px 10px;display:flex;flex-direction:column;gap:8px">'
        f'<div style="display:flex;align-items:baseline;justify-content:space-between">{eyebrow("What&rsquo;s new in " + new)}'
        f'<span style="font-size:12px;color:{T["ink3"]};font-variant-numeric:tabular-nums">Released 23 Dec &middot; 18 MB</span></div>'
        f'<ul style="list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:4px;font-size:12.5px;line-height:1.45;color:{T["ink2"]}">'
        f'{note("Developer finds Bun and Bazel caches.")}'
        f'{note("Duplicates can replace extra copies with clones, so every file stays.")}'
        f'{note("Faster scans of folders with many small files.")}</ul>'
        f'<div style="margin-left:-11px">{btn("Full release notes", "ghost", size="s", trail="reveal")}</div></div>'
    )

    def checkrow(first, ico, name, text, mark):
        top = "" if first else f"border-top:1px solid {T['line']};"
        return (
            f'<div style="{top}display:flex;align-items:center;gap:10px;min-height:38px;padding:0 14px">'
            f'<span aria-hidden="true" style="display:flex;color:{T["ink3"]}">{icon(ico, 16)}</span>'
            f'<span style="width:124px;flex-shrink:0;font-weight:500">{name}</span>'
            f'<span style="flex-grow:1;min-width:0;font-size:12px;color:{T["ink3"]};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{text}</span>{mark}</div>'
        )

    checks = set_group(chk_title, (
        checkrow(True, "key", "Release signature", "Signed with the key built into this copy", marks[0])
        + checkrow(False, "doc", "Checksum", "The download matches the signed file list", marks[1])
        + checkrow(False, "hammer", "Apple developer", "Same developer as the copy it replaced" if state == "done" else "Same developer as the copy you run now", marks[2])
        + checkrow(False, "shieldcheck", "Notarization", "Accepted by macOS as checked by Apple", marks[3])
    ), chk_right, chk_foot)
    opts = set_group("Checking for new versions", setrow(
        True, "Check GitHub once a day for new versions", "Only the release list is fetched; nothing about you is sent.",
        switch(True, "Check GitHub once a day for new versions"),
    ), checked)
    return set_page("Updates", panel(head + bar + notes, extra="overflow:hidden") + checks + opts)


# ------------------------------------------------------------------ first run: Full Disk Access
def onboarding():
    base = overview_ready("ob", ask=False)

    def step(n, text):
        return (
            f'<li style="display:flex;align-items:center;gap:12px;min-height:34px"><span aria-hidden="true" style="display:inline-flex;align-items:center;justify-content:center;width:22px;height:22px;'
            f'border-radius:11px;background:{T["glassOn"]};font-size:12px;font-weight:600;flex-shrink:0;font-variant-numeric:tabular-nums">{n}</span><span>{text}</span></li>'
        )

    def promise(text):
        return (
            f'<li style="display:flex;align-items:flex-start;gap:10px;color:{T["ink2"]};font-size:12.5px;line-height:1.45">'
            f'<span style="color:{T["accentText"]};padding-top:2px;display:flex">{icon("check", 14, sw=2.2)}</span><span>{text}</span></li>'
        )

    sheet = (
        f'<section role="dialog" aria-label="Full Disk Access" style="position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);width:540px;padding:30px 30px 24px;'
        f'border-radius:22px;background:{T["panel"]};border:1px solid {T["line2"]};box-shadow:0 40px 90px rgba(0,0,0,0.6);display:flex;flex-direction:column;gap:18px">'
        f'{appmark(60, "obi")}'
        f'<div style="display:flex;flex-direction:column;gap:8px"><h1 style="font-size:23px;font-weight:600;letter-spacing:-0.02em">Let Sauber see the whole disk</h1>'
        f'<p style="font-size:13.5px;line-height:1.5;color:{T["ink2"]};text-wrap:pretty">macOS keeps every app out of Mail, Messages, Safari and other apps&rsquo; data until you allow it. '
        f'Without that, a scan misses most caches and cannot say what is filling your disk.</p></div>'
        f'<ol style="margin:0;padding:8px 14px;list-style:none;border-radius:12px;background:{T["well"]};border:1px solid {T["line"]};display:flex;flex-direction:column;gap:2px">'
        f'{step(1, "Open Privacy &amp; Security and choose Full Disk Access.")}{step(2, "Click +, pick Sauber, and confirm the warnings macOS shows.")}{step(3, "Quit and reopen Sauber. The first scan starts on its own.")}</ol>'
        f'<ul style="margin:0;padding:0 4px;list-style:none;display:flex;flex-direction:column;gap:7px">'
        f'{promise("Scanning only reads. Nothing is deleted until you choose Clean.")}'
        f'{promise("Your own files go to the Trash, so you can put them back.")}'
        f'{promise("Nothing about your files leaves this Mac. There is no account and no analytics.")}</ul>'
        f'<div style="display:flex;align-items:center;justify-content:flex-end;gap:8px;padding-top:4px">'
        f'{btn("Scan Without It", "ghost", size="l", href="Scanning.dc.html")}{btn("Open Privacy &amp; Security", "primary", size="l", href="Scanning.dc.html")}</div></section>'
    )
    return (
        f'<div style="{base_style(W, H)}"><div aria-hidden="true" inert>{base}</div>'
        f'<div aria-hidden="true" style="position:absolute;inset:0;background:rgba(6,7,8,0.66)"></div>{sheet}</div>'
    )


# ------------------------------------------------------------------ identity sheet
def identity():
    def h(text):
        return f'<h2 style="font-size:12px;font-weight:600;color:{T["ink3"]}">{text}</h2>'

    def chip(name, hexv, border=False):
        b = f"border:1px solid {T['line2']};" if border else ""
        return (
            f'<div style="display:flex;flex-direction:column;gap:6px;width:92px"><span aria-hidden="true" style="height:48px;border-radius:10px;background:{hexv};{b}"></span>'
            f'<span style="font-size:12px;font-weight:500">{name}</span>{mono(hexv, T["ink3"], 11)}</div>'
        )

    dark = "".join(chip(n, v, b) for n, v, b in (
        ("Graphite", "#101214", True), ("Panel", "#17191C", True), ("Slate", "#3A4149", False), ("Mint", "#3EDDB8", False),
        ("Amber", "#F0B24C", False), ("Coral", "#FF7A6B", False), ("Ink", "#F1F3F4", False),
    ))
    light = "".join(chip(n, v, b) for n, v, b in (
        ("Paper", "#F3F4F6", False), ("Panel", "#FFFFFF", False), ("Slate", "#8A949F", False), ("Mint", "#0B7F6D", False),
        ("Amber", "#9A5200", False), ("Coral", "#B93227", False), ("Ink", "#14181C", True),
    ))

    def state(kind, name, text):
        return (
            f'<div style="display:flex;align-items:center;gap:12px">{swatch(kind, 26)}'
            f'<div><div style="font-weight:600">{name}</div><div style="font-size:12px;color:{T["ink3"]}">{text}</div></div></div>'
        )

    states = (
        state("keep", "Keep", "Yours. Sauber leaves it alone.")
        + state("review", "Worth a look", "Probably safe, but your call.")
        + state("safe", "Safe to clear", "Rebuilt or downloaded again on demand.")
        + state("freed", "Cleared just now", "Space the last clean gave back.")
        + state("free", "Free", "Already empty.")
    )
    icons = (
        f'<div style="display:flex;align-items:flex-end;gap:22px">{appmark(196, "id1")}'
        f'<div style="display:flex;flex-direction:column;gap:14px;align-items:flex-start">{appmark(64, "id2")}{appmark(32, "id3")}{appmark(16, "id4", 3)}</div></div>'
    )
    bars = (
        f'<div style="display:flex;gap:10px"><span style="display:inline-flex;align-items:center;justify-content:center;width:44px;height:28px;border-radius:7px;background:#1E2125;color:#F1F3F4">{glyph(16, label="Menu bar glyph on a dark bar")}</span>'
        f'<span style="display:inline-flex;align-items:center;justify-content:center;width:44px;height:28px;border-radius:7px;background:#E9ECEF;color:#14181C">{glyph(16, label="Menu bar glyph on a light bar")}</span></div>'
    )
    word = f'<div style="font-size:54px;font-weight:600;letter-spacing:-0.04em;line-height:1">Sauber<span style="color:{T["accentText"]}">.</span></div>'
    left = (
        f'<div style="display:flex;flex-direction:column;gap:26px;width:330px;flex-shrink:0">'
        f'<div style="display:flex;flex-direction:column;gap:14px">{h("App icon")}{icons}</div>'
        f'<div style="display:flex;flex-direction:column;gap:12px">{h("Menu bar")}{bars}</div>'
        f'<div style="display:flex;flex-direction:column;gap:12px">{h("Wordmark")}{word}</div>'
        f'<div style="display:flex;flex-direction:column;gap:12px">{h("Tile states")}<div style="display:flex;flex-direction:column;gap:10px">{states}</div></div></div>'
    )
    type_rows = "".join(
        f'<div style="display:flex;align-items:baseline;gap:18px"><span style="width:112px;flex-shrink:0;font-size:12px;color:{T["ink3"]}">{label}</span><span style="{st};white-space:nowrap">{sample}</span></div>'
        for label, st, sample in (
            ("Figure, 60 / 600", "font-size:60px;font-weight:600;letter-spacing:-0.035em;line-height:1;font-variant-numeric:tabular-nums", "183.3 GB"),
            ("Summary, 30 / 600", "font-size:30px;font-weight:600;letter-spacing:-0.03em;line-height:1.1", "267.8 GB found"),
            ("Title, 15 / 600", "font-size:15px;font-weight:600;letter-spacing:-0.01em", "Large &amp; Old Files"),
            ("Body, 13 / 400", f"font-size:13px;color:{T['ink2']}", "Caches and build folders are deleted. Your own files go to the Trash."),
            ("Path, 11.5 mono", f"font-family:{MONO};font-size:11.5px;color:{T['ink3']}", "~/Library/Developer/CoreSimulator/Devices"),
        )
    )
    controls = (
        f'<div style="display:flex;flex-wrap:wrap;align-items:center;gap:12px">{btn("Clean 183.3 GB", "primary", size="l")}{btn("Review everything", "glass", size="l")}'
        f'{btn("Rescan", "glass", "refresh")}{btn("Run", "accentghost", "play")}{btn("Uninstall", "danger", "trash")}</div>'
        f'<div style="display:flex;flex-wrap:wrap;align-items:center;gap:14px">{seg([("Stale only", None, True, None), ("Everything", None, False, None)], "Sample")}{filt("Over 1 GB")}'
        f'{search("Search files", 170)}{check("on", "Checked")}{check("mixed", "Partly checked")}{check("off", "Unchecked")}{switch(True, "On")}{switch(False, "Off")}</div>'
        f'<div style="display:flex;flex-wrap:wrap;align-items:center;gap:10px">{pill("Clear", "accent", "check")}{pill("Update", "accent")}{pill("2 new", "amber")}{pill("Holds data", "amber")}{pill("Unsigned", "red")}{pill("Off")}</div>'
    )
    right = (
        f'<div style="display:flex;flex-direction:column;gap:28px;min-width:0;flex-grow:1">'
        f'<div style="display:flex;flex-direction:column;gap:14px">{h("Colour, dark")}<div style="display:flex;gap:14px">{dark}</div></div>'
        f'<div style="display:flex;flex-direction:column;gap:14px">{h("Colour, light")}<div style="display:flex;gap:14px">{light}</div></div>'
        f'<div style="display:flex;flex-direction:column;gap:14px">{h("Type, SF Pro")}<div style="display:flex;flex-direction:column;gap:12px">{type_rows}</div></div>'
        f'<div style="display:flex;flex-direction:column;gap:14px">{h("Controls")}{controls}</div></div>'
    )
    return f'<div style="{base_style(W, H)};display:flex;gap:64px;padding:44px 56px">{left}{right}</div>'
