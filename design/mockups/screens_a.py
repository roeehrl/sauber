"""Overview: the scan flow (ready, scanning, results, done)."""
from kit import *  # noqa: F401,F403
import kit


def big(number, unit="GB", size=60):
    u = f'<span style="font-weight:400;color:{T["ink2"]};margin-left:{round(size * 0.14)}px">{unit}</span>' if unit else ""
    return (
        f'<span style="font-size:{size}px;font-weight:600;letter-spacing:-0.035em;line-height:1;font-variant-numeric:tabular-nums">{number}{u}</span>'
    )


def stat(label, value, color=None):
    return (
        f'<div style="display:flex;flex-direction:column;gap:5px"><span style="font-size:11.5px;color:{T["ink3"]}">{label}</span>'
        f'<span style="font-size:21px;font-weight:600;letter-spacing:-0.02em;font-variant-numeric:tabular-nums;color:{color or T["ink"]}">{value}</span></div>'
    )


def hero(eyebrow_text, headline, sub, right=""):
    return (
        f'<section style="display:flex;align-items:flex-end;justify-content:space-between;gap:32px;padding:8px 0 24px">'
        f'<div style="display:flex;flex-direction:column;gap:11px;min-width:0">{eyebrow(eyebrow_text)}'
        f'<div style="display:flex;align-items:baseline;gap:14px">{headline}</div>'
        f'<p style="color:{T["ink2"]};min-height:18px;line-height:18px">{sub}</p></div>'
        f'<div style="display:flex;align-items:flex-end;gap:20px;padding-bottom:2px;flex-shrink:0">{right}</div>'
        f"</section>"
    )


def tagline(text):
    return f'<span style="font-size:19px;color:{T["ink2"]};letter-spacing:-0.01em">{text}</span>'


def before_after(a_label, a, b_label, b):
    return (
        stat(a_label, a)
        + f'<span style="color:{T["ink3"]};padding-bottom:5px">{icon("arrow", 18)}</span>'
        + stat(b_label, b, T["accentText"])
    )


def row(first, lead, ico, title, detail, size="", sub="", action="", tone="neutral", strong=True):
    top = "" if first else f"border-top:1px solid {T['line']};"
    right = ""
    if size or sub:
        right = (
            f'<div style="text-align:right;flex-shrink:0"><div style="font-size:14px;font-weight:600;font-variant-numeric:tabular-nums;color:{T["ink"] if strong else T["ink2"]}">{size}</div>'
            f'<div style="font-size:11.5px;color:{T["ink3"]};font-variant-numeric:tabular-nums">{sub}</div></div>'
        )
    return (
        f'<div class="row" style="{top}display:flex;align-items:center;gap:14px;height:58px;padding:0 8px 0 14px">'
        f"{lead}{icontile(ico, 30, tone)}"
        f'<div style="flex-grow:1;min-width:0"><div style="font-size:13.5px;font-weight:600">{title}</div>'
        f'{clip(detail, T["ink3"], 12)}</div>{right}{action}</div>'
    )


def review_link(href, text="Review"):
    return (
        f'<a class="btn" href="{href}" style="display:flex;align-items:center;gap:1px;height:30px;padding:0 6px 0 12px;border-radius:15px;'
        f'color:{T["ink2"]};font-size:12.5px;font-weight:500;flex-shrink:0">{text}{icon("chev", 14)}</a>'
    )


def spacer(w=58):
    return f'<span style="width:{w}px;flex-shrink:0"></span>'


def health_row(first, ico, title, detail, right, href, tone="neutral"):
    top = "" if first else f"border-top:1px solid {T['line']};"
    return (
        f'<a class="row" href="{href}" style="{top}display:flex;align-items:center;gap:12px;height:58px;padding:0 10px 0 14px">'
        f"{icontile(ico, 30, tone)}"
        f'<div style="flex-grow:1;min-width:0"><div style="font-size:13.5px;font-weight:600">{title}</div>'
        f'{clip(detail, T["ink3"], 12)}</div>'
        f'{right}<span style="color:{T["ink3"]};display:flex">{icon("chev", 14)}</span></a>'
    )


def panel_head(title, right=""):
    return (
        f'<div style="display:flex;align-items:center;justify-content:space-between;height:40px;padding:4px 14px 0">'
        f'<h2 style="font-size:12px;font-weight:600;color:{T["ink2"]}">{title}</h2>'
        f'<span style="font-size:11.5px;color:{T["ink3"]};font-variant-numeric:tabular-nums">{right}</span></div>'
    )


def lower(left, right):
    col = "display:flex;flex-direction:column"
    return (
        f'<div style="display:grid;grid-template-columns:minmax(0,1.5fr) minmax(0,1fr);gap:16px;margin-top:22px">'
        f"{panel(left, extra=col)}{panel(right, extra=col)}</div>"
    )


def status_dot(kind):
    """Lead glyph for rows that carry a state instead of a checkbox."""
    if kind == "done":
        return f'<span style="display:flex;color:{T["accentText"]}">{icon("check", 16, sw=2.2, label="Done")}</span>'
    if kind == "busy":
        return spinner(16)
    return f'<span aria-hidden="true" style="width:16px;height:16px;display:flex;align-items:center;justify-content:center"><span style="width:6px;height:6px;border-radius:3px;background:{T["line2"]}"></span></span>'


SCAN_CSS = (
    "@keyframes spin{to{transform:rotate(360deg)}}\n"
    ".spin{animation:spin .9s linear infinite;transform-origin:50% 50%}\n"
    "@keyframes sweep{from{transform:translateX(-260px)}to{transform:translateX(980px)}}\n"
    ".sweep{animation:sweep 2.6s cubic-bezier(.4,0,.6,1) infinite}\n"
    "@media (prefers-reduced-motion: reduce){.spin,.sweep{animation:none}}\n"
)


# ------------------------------------------------------------------ results (the hero screen)
def overview_results(uid="ov"):
    top = hero(
        "Macintosh HD &middot; scanned 1 minute ago",
        big("183.3") + tagline("safe to clear"),
        "Another 125.5 GB is worth a look. Nothing is removed until you choose Clean.",
        before_after("Free now", "194.8 GB", "After cleaning", "378.1 GB"),
    )
    tiles = tilemap(
        uid, [(491, "keep"), (126, "review"), (183, "safe"), (195, "free")],
        label="Disk map of Macintosh HD: 491 GB to keep, 126 GB worth a look, 183 GB safe to clear, 195 GB free",
    )
    leg = legend([
        ("keep", "Keep", "491.1 GB"), ("review", "Worth a look", "125.5 GB"),
        ("safe", "Safe to clear", "183.3 GB"), ("free", "Free", "194.8 GB"),
    ])
    found = (
        panel_head("Space to clear", "183.3 GB selected")
        + row(True, check("mixed", "Include Developer"), "code", "Developer", "Simulators, package caches, stale build folders", "164.7 GB", "of 267.8 GB found", review_link("Developer.dc.html"), "accent")
        + row(False, check("on", "Include System Junk"), "sparkle", "System Junk", "Logs, app caches, browser caches, updater leftovers", "18.6 GB", "all of it", review_link("SystemJunk.dc.html"), "accent")
        + row(False, check("off", "Include Large and Old Files"), "archive", "Large &amp; Old Files", "41 files over 1 GB, unopened for a year or more", "22.4 GB", "your call", review_link("LargeFiles.dc.html"), strong=False)
    )
    health = (
        panel_head("Also checked")
        + health_row(True, "window", "Applications", "6 updates &middot; 2 not opened in 6 months", "", "Applications.dc.html")
        + health_row(False, "power", "Startup Items", "14 items run without asking", pill("2 new", "amber"), "Startup.dc.html")
        + health_row(False, "shieldcheck", "Protection", "No known malware in 64 apps", pill("Clear", "accent", "check"), "Protection.dc.html")
    )
    foot = footer_bar(
        "Caches and build folders are deleted. Your own files go to the Trash.",
        btn("Review everything", "glass", size="l", href="SystemJunk.dc.html") + btn("Clean 183.3 GB", "primary", size="l", href="Done.dc.html"),
    )
    body = top + tiles + f'<div style="margin-top:14px">{leg}</div>' + lower(found, health) + foot
    return window("overview", "Overview", body, btn("Rescan", "glass", "refresh", href="Scanning.dc.html"), update="available")


# ------------------------------------------------------------------ ready (before the first scan)
def overview_ready(uid="rd", ask=True):
    top = hero(
        "Macintosh HD &middot; not scanned yet",
        big("799.9") + tagline("in use of 994.7 GB"),
        "194.8 GB is free. A scan shows what is safe to clear and what deserves a look.",
        btn("Scan Macintosh HD", "primary", size="l", href="Scanning.dc.html"),
    )
    tiles = tilemap(uid, [(800, "keep"), (195, "free")], label="Disk map of Macintosh HD: 800 GB in use, 195 GB free")
    leg = legend([("keep", "In use", "799.9 GB"), ("free", "Free", "194.8 GB")])
    wait = f'<span style="font-size:12px;color:{T["ink3"]};flex-shrink:0;padding-right:10px">Not scanned</span>'
    found = (
        panel_head("Space to clear")
        + row(True, status_dot("idle"), "code", "Developer", "Xcode, simulators, package caches, build folders, containers", action=wait)
        + row(False, status_dot("idle"), "sparkle", "System Junk", "Logs, app caches, browser caches, updater leftovers", action=wait)
        + row(False, status_dot("idle"), "archive", "Large &amp; Old Files", "Big files you have not opened in a long time", action=wait)
    )
    health = (
        panel_head("Also checked")
        + health_row(True, "window", "Applications", "Updates, unused apps, leftovers", "", "Applications.dc.html")
        + health_row(False, "power", "Startup Items", "What runs at login and in the background", "", "Startup.dc.html")
        + health_row(False, "shield", "Protection", "Known malware and suspicious launch items", "", "Protection.dc.html")
    )
    foot = footer_bar("A full scan takes about a minute on this Mac. Scanning only reads; it changes nothing.", "")
    body = top + tiles + f'<div style="margin-top:14px">{leg}</div>' + lower(found, health) + foot
    return window("overview", "Overview", body, "", badges=False, disk="idle", update="ask" if ask else None)


# ------------------------------------------------------------------ scanning
def overview_scanning(uid="sc"):
    progress = (
        f'<div style="display:flex;flex-direction:column;gap:8px;width:220px">'
        f'<div style="display:flex;align-items:baseline;justify-content:space-between"><span style="font-size:21px;font-weight:600;letter-spacing:-0.02em;font-variant-numeric:tabular-nums">62%</span>'
        f'<span style="font-size:11.5px;color:{T["ink3"]}">about 25 seconds left</span></div>'
        f'<div role="progressbar" aria-label="Scan progress" aria-valuenow="62" aria-valuemin="0" aria-valuemax="100" style="height:5px;border-radius:3px;background:{T["free"]};overflow:hidden">'
        f'<div style="width:62%;height:5px;border-radius:3px;background:{T["mark"]}"></div></div></div>'
    )
    top = hero(
        "Scanning Macintosh HD",
        big("112.4") + tagline("found so far"),
        mono("~/Library/Developer/CoreSimulator/Devices/7A030354/data/Library/Caches", T["ink3"], 12),
        progress,
    )
    svg = tilemap(
        uid, [(384, "keep"), (112, "found"), (304, "dim"), (195, "free")],
        label="Disk map while scanning: 496 GB examined, 112 GB of it clearable, 304 GB still to scan, 195 GB free",
    )
    band = (
        f'<div class="sweep" aria-hidden="true" style="position:absolute;top:-6px;bottom:-6px;left:0;width:240px;transform:translateX(280px);'
        f'background:linear-gradient(90deg, rgba(62,221,184,0) 0%, rgba(62,221,184,0.16) 78%, rgba(62,221,184,0.5) 100%);'
        f'border-right:1.5px solid {T["mark"]};pointer-events:none"></div>'
    )
    tiles = f'<a href="Main.dc.html" aria-label="Disk map, scanning" style="position:relative;display:block;overflow:hidden;margin:-6px 0;padding:6px 0">{svg}{band}</a>'
    leg = legend([("keep", "Examined", "495.6 GB"), ("safe", "Clearable so far", "112.4 GB"), ("keep4", "Still to scan", "304.3 GB"), ("free", "Free", "194.8 GB")])
    busy = lambda t: f'<span style="font-size:12px;color:{T["ink2"]};flex-shrink:0;padding-right:10px;font-variant-numeric:tabular-nums">{t}</span>'
    found = (
        panel_head("Space to clear", "2 of 3 areas left")
        + row(True, status_dot("busy"), "code", "Developer", "Measuring simulators and build folders", action=busy("93.8 GB so far"), tone="accent")
        + row(False, status_dot("done"), "sparkle", "System Junk", "Logs, app caches, browser caches, updater leftovers", action=busy("18.6 GB"), tone="accent")
        + row(False, status_dot("idle"), "archive", "Large &amp; Old Files", "Waiting for the file index", action=busy("Queued"))
    )
    health = (
        panel_head("Also checked")
        + health_row(True, "window", "Applications", "64 apps read &middot; checking for updates", spinner(15), "Applications.dc.html")
        + health_row(False, "power", "Startup Items", "14 items found", status_dot("done"), "Startup.dc.html")
        + health_row(False, "shield", "Protection", "Queued", "", "Protection.dc.html")
    )
    foot = footer_bar("You can keep working. Sauber only reads during a scan.", btn("Stop", "glass", "stop", size="l", href="Ready.dc.html"))
    body = top + tiles + f'<div style="margin-top:14px">{leg}</div>' + lower(found, health) + foot
    return window("overview", "Overview", body, "", badges=False, disk="idle")


# ------------------------------------------------------------------ done
def overview_done(uid="dn"):
    word = f'<span style="font-size:60px;font-weight:600;letter-spacing:-0.04em;line-height:1">Sauber<span style="color:{T["accentText"]}">.</span></span>'
    top = hero(
        "Finished in 38 seconds",
        word + tagline("183.3 GB cleared"),
        "3,124 items removed. Nothing went to the Trash, because everything cleared can be rebuilt or downloaded again.",
        before_after("Free before", "194.8 GB", "Free now", "378.1 GB"),
    )
    tiles = tilemap(
        uid, [(491, "keep"), (126, "review"), (183, "freed"), (195, "free")],
        label="Disk map after cleaning: 491 GB kept, 126 GB still worth a look, 183 GB just cleared, 195 GB already free",
    )
    leg = legend([("keep", "Keep", "491.1 GB"), ("review", "Worth a look", "125.5 GB"), ("freed", "Cleared just now", "183.3 GB"), ("free", "Free before", "194.8 GB")])
    done = (
        panel_head("Cleared", "183.3 GB")
        + row(True, status_dot("done"), "code", "Developer", "Simulators, Gradle, package caches, stale build folders", "164.7 GB", "961 items", spacer(8), "accent")
        + row(False, status_dot("done"), "sparkle", "System Junk", "Logs, app caches, browser caches, updater leftovers", "18.6 GB", "2,163 items", spacer(8), "accent")
        + row(False, status_dot("idle"), "doc", "Cleaning log", "Every path removed, with sizes, kept for 30 days", action=review_link("Maintenance.dc.html", "Open"))
    )
    nxt = (
        panel_head("Next")
        + health_row(True, "code", "103.1 GB more in Developer", "Fresh build folders and idle container disks", "", "Developer.dc.html")
        + health_row(False, "archive", "22.4 GB in Large &amp; Old Files", "41 files waiting for your call", "", "LargeFiles.dc.html")
        + health_row(False, "cal", "Scan every week", "Sundays at 10:00, report only", pill("Off"), "Settings.dc.html")
    )
    foot = footer_bar("Sauber never empties the Trash or deletes your documents on its own.", btn("Scan again", "glass", "refresh", size="l", href="Scanning.dc.html") + btn("Done", "primary", size="l", href="Main.dc.html"))
    body = top + tiles + f'<div style="margin-top:14px">{leg}</div>' + lower(done, nxt) + foot
    return window("overview", "Overview", body, "", disk="clean")
