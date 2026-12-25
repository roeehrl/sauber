"""Clean: System Junk (review pattern), Developer, Large & Old Files, Duplicates."""
from kit import *  # noqa: F401,F403


def summary(size, text):
    return (
        f'<div style="display:flex;align-items:baseline;gap:12px;padding:4px 0 18px">'
        f'<span style="font-size:30px;font-weight:600;letter-spacing:-0.03em;font-variant-numeric:tabular-nums;white-space:nowrap">{size}</span>'
        f'<span style="color:{T["ink2"]}">{text}</span></div>'
    )


def phead(title, right="", ico=None, sub=None, tone="neutral"):
    lead = icontile(ico, 28, tone) if ico else ""
    s = f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{T["ink3"]};white-space:nowrap">{sub}</span>' if sub else ""
    return (
        f'<div style="display:flex;align-items:center;gap:10px;height:46px;padding:0 14px;flex-shrink:0">{lead}'
        f'<h2 style="font-size:13.5px;font-weight:600;white-space:nowrap">{title}</h2>{s}<div style="flex-grow:1"></div>'
        f'<span style="font-size:12px;color:{T["ink3"]};font-variant-numeric:tabular-nums;white-space:nowrap">{right}</span></div>'
    )


def two_line(name, path, name_weight=500):
    return (
        f'<div style="display:flex;flex-direction:column;gap:1px;min-width:0">{clip(name, T["ink"], 12.5, name_weight)}'
        f'{clip(path, T["ink3"], 11, None, MONO)}</div>'
    )


def num(text, strong=False):
    return f'<span style="font-variant-numeric:tabular-nums;white-space:nowrap;color:{T["ink"] if strong else T["ink2"]};font-weight:{600 if strong else 400}">{text}</span>'


def catrow(state, name, size, selected=False):
    bg = f"background:{T['panel2']};" if selected else ""
    return (
        f'<div class="row" style="{bg}display:flex;align-items:center;gap:10px;height:40px;padding:0 10px;border-radius:9px">'
        f'{check(state, f"Include {name}")}<span style="flex-grow:1;font-weight:500">{name}</span>'
        f'<span style="font-size:12px;color:{T["ink2"]};font-variant-numeric:tabular-nums">{size}</span></div>'
    )


def leftalone(name, why):
    return (
        f'<div style="display:flex;align-items:flex-start;gap:10px;padding:7px 10px">'
        f'<span style="color:{T["ink3"]};padding-top:1px">{icon("lock", 15)}</span>'
        f'<div style="min-width:0"><div style="font-weight:500;color:{T["ink2"]}">{name}</div>'
        f'<div style="font-size:11.5px;color:{T["ink3"]}">{why}</div></div></div>'
    )


def note_block(title, text):
    return (
        f'<div style="display:flex;flex-direction:column;gap:5px">{eyebrow(title)}'
        f'<p style="font-size:12.5px;line-height:1.45;color:{T["ink2"]};text-wrap:pretty">{text}</p></div>'
    )


def rule():
    return f'<div aria-hidden="true" style="height:1px;background:{T["line"]};flex-shrink:0"></div>'


def inspector(head, body, actions):
    return panel(
        f'<div style="display:flex;flex-direction:column;gap:14px;padding:16px;height:100%">{head}{body}'
        f'<div style="flex-grow:1"></div><div style="display:flex;gap:8px">{actions}</div></div>',
        extra="min-height:0",
    )


def insp_head(ico, name, kind, path=None, tone="neutral"):
    p = f'<div style="font-family:{MONO};font-size:11px;line-height:1.5;color:{T["ink3"]}">{wb(path)}</div>' if path else ""
    return (
        f'<div style="display:flex;flex-direction:column;gap:10px"><div style="display:flex;align-items:center;gap:11px">{icontile(ico, 36, tone)}'
        f'<div style="min-width:0"><div style="font-size:14px;font-weight:600">{name}</div>'
        f'<div style="font-size:12px;color:{T["ink3"]}">{kind}</div></div></div>{p}</div>'
    )


# ------------------------------------------------------------------ System Junk: the review pattern
def system_junk():
    cats = (
        f'<div style="display:flex;flex-direction:column;gap:2px;padding:8px">'
        + catrow("on", "Logs", "8.4 GB", True)
        + catrow("on", "App caches", "5.9 GB")
        + catrow("on", "Updater leftovers", "2.2 GB")
        + catrow("on", "Browser caches", "1.6 GB")
        + catrow("on", "Thumbnail caches", "0.5 GB")
        + "</div>"
        + f'<div style="flex-grow:1"></div><div style="padding:6px 8px 10px;border-top:1px solid {T["line"]}">'
        + f'<div style="font-size:11px;font-weight:600;color:{T["ink3"]};padding:8px 10px 4px">Left alone</div>'
        + leftalone("Language files", "Small gain, and updates put them back.")
        + leftalone("Document versions", "Deleting them erases file history.")
        + leftalone("Trash, 0.5 GB", "Holds your files. Yours to empty.")
        + "</div>"
    )
    left = panel(cats, extra="display:flex;flex-direction:column;min-height:0")

    data = [
        ("Rowing Trainer", "~/Library/Logs/Rowing Trainer", "Today", "7.9 GB", True),
        ("CoreSimulator", "~/Library/Logs/CoreSimulator", "Yesterday", "212 MB", False),
        ("DiagnosticReports", "~/Library/Logs/DiagnosticReports", "3 days ago", "96 MB", False),
        ("Homebrew", "~/Library/Logs/Homebrew", "12 Dec", "61 MB", False),
        ("JetBrains", "~/Library/Logs/JetBrains", "2 Nov", "48 MB", False),
        ("Google", "~/Library/Logs/Google", "30 Oct", "41 MB", False),
        ("Seat Planner", "~/Library/Logs/Seat Planner", "21 Oct", "17 MB", False),
        ("com.apple.xcode", "~/Library/Logs/com.apple.dt.Xcode", "9 Oct", "11 MB", False),
        ("1,894 smaller logs", "~/Library/Logs and /Library/Logs", "", "14 MB", False),
    ]
    rows = [
        ([check("on", f"Include {n}"), two_line(n, p), num(d), num(s, sel)], sel)
        for n, p, d, s, sel in data
    ]
    tbl = table([("", 7, "left"), ("Name", 51, "left"), ("Changed", 21, "left"), ("Size", 21, "right")], rows, 46, rowhead=1)
    mid = panel(
        phead("Logs", "1,902 files &middot; 8.4 GB", sub="Largest first") + f'<div style="padding:0 4px 4px">{tbl}</div>',
        extra="display:flex;flex-direction:column;min-height:0;overflow:hidden",
    )

    insp = inspector(
        insp_head("doc", "Rowing Trainer", "Folder of log files", "~/Library/Logs/Rowing Trainer"),
        kv([("Size", "7.9 GB"), ("Files", "14"), ("Newest", "Today, 09:12"), ("Oldest", "2 Mar 2025")])
        + rule()
        + note_block("Why it is safe", "Logs record what an app did. The app starts new ones the next time it runs, so the only thing you lose is history you were not reading.")
        + note_block("What happens", "Deleted right away. Logs never go to the Trash."),
        btn("Reveal", "glass", "reveal", fit=True) + btn("Exclude", "glass", fit=True),
    )
    body = (
        summary("18.6 GB", "in 5 kinds of junk. All of it can go; apps rebuild what they need.")
        + f'<div style="display:grid;grid-template-columns:232px minmax(0,1fr) 264px;gap:14px;flex-grow:1;min-height:0">{left}{mid}{insp}</div>'
        + footer_bar("18.6 GB selected in 5 kinds &middot; 2,163 items. Caches of apps that are open are skipped.", btn("Clean 18.6 GB", "primary", size="l", href="Done.dc.html"))
    )
    return window("junk", "System Junk", body, search("Search junk") + btn("Rescan", "glass", "refresh", href="Scanning.dc.html"))


# ------------------------------------------------------------------ Developer
def devrow(state, name, detail, size, of=None, first=False, tag="", two=False):
    top = "" if first else f"border-top:1px solid {T['line']};"
    sub = f'<div style="font-size:11.5px;color:{T["ink3"]};font-variant-numeric:tabular-nums">of {of}</div>' if of else ""
    if two:
        text = (
            f'<div style="flex-grow:1;min-width:0;display:flex;flex-direction:column;gap:1px"><div style="font-weight:500">{name}</div>'
            f'{clip(detail, T["ink3"], 12)}</div>'
        )
        h = 46
    else:
        text = (
            f'<span style="font-weight:500;white-space:nowrap;flex-shrink:0">{name}</span>'
            f'<div style="flex-grow:1;min-width:0">{clip(detail, T["ink3"], 11, None, MONO)}</div>'
        )
        h = 34
    return (
        f'<div class="row" style="{top}display:flex;align-items:center;gap:11px;height:{h}px;padding:0 14px">'
        f'{check(state, f"Include {name}")}{text}{tag}'
        f'<div style="text-align:right;flex-shrink:0"><div style="font-weight:600;font-variant-numeric:tabular-nums">{size}</div>{sub}</div></div>'
    )


def stalebar(stale, total, scale):
    """Two-part bar: stale (accent) and fresh (neutral), both to the same GB scale."""
    w = 150
    a = round(stale / scale * w)
    b = round((total - stale) / scale * w)
    return (
        f'<span aria-hidden="true" style="display:flex;gap:2px;width:{w}px;flex-shrink:0">'
        f'<span style="width:{a}px;height:6px;border-radius:3px;background:{T["mark"]}"></span>'
        f'<span style="width:{b}px;height:6px;border-radius:3px;background:{T["keep2"]}"></span></span>'
    )


def developer():
    col = "display:flex;flex-direction:column"
    packages = panel(
        phead("Package caches", "55.5 GB &middot; all selected", "box", tone="accent")
        + devrow("on", "Gradle", "~/.gradle/caches", "25.8 GB")
        + devrow("on", "uv", "uv cache clean", "9.4 GB")
        + devrow("on", "Go build cache", "go clean -cache", "5.2 GB")
        + devrow("on", "CocoaPods", "pod cache clean --all", "4.6 GB")
        + devrow("on", "pnpm store", "pnpm store prune", "4.2 GB")
        + devrow("on", "Playwright browsers", "~/Library/Caches/ms-playwright", "2.8 GB")
        + devrow("on", "npm", "npm cache clean --force", "1.8 GB")
        + devrow("on", "Cargo registry", "~/.cargo/registry/cache", "1.7 GB"),
        extra=col,
    )
    containers = panel(
        phead("Containers", "7.0 of 24.3 GB selected", "layers", tone="accent")
        + devrow("on", "Unused images", "docker image prune -a", "5.3 GB")
        + devrow("on", "Stopped containers", "docker container prune", "1.7 GB")
        + devrow("off", "Unused volumes", "docker volume prune", "1.4 GB", tag=pill("Holds data", "amber"))
        + devrow("off", "Stopped Colima profiles", "colima delete build e2e", "15.9 GB", tag=pill("Holds data", "amber")),
        extra=col,
    )
    xcode = panel(
        phead("Xcode", "42.7 of 66.4 GB selected", "hammer", tone="accent")
        + devrow("on", "DerivedData", "Build products and indexes for 23 projects", "7.4 GB", two=True)
        + devrow("mixed", "Simulators", "9 of 15 devices not booted in 60 days", "28.9 GB", "46.2 GB", two=True)
        + devrow("mixed", "Device support", "iOS 26.1 symbols go; iOS 27.2 stays", "6.4 GB", "12.8 GB", two=True),
        extra=col,
    )

    def buildrow(name, count, stale, total, first=False):
        top = "" if first else f"border-top:1px solid {T['line']};"
        return (
            f'<div class="row" style="{top}display:flex;align-items:center;gap:11px;height:46px;padding:0 14px">'
            f'{check("mixed", f"Include {name}")}'
            f'<div style="flex-grow:1;min-width:0;display:flex;flex-direction:column;gap:1px"><div style="font-weight:500;font-family:{MONO};font-size:12px">{name}</div>'
            f'<div style="font-size:12px;color:{T["ink3"]}">{count}</div></div>{stalebar(stale, total, 39.6)}'
            f'<div style="text-align:right;flex-shrink:0;width:70px"><div style="font-weight:600;font-variant-numeric:tabular-nums">{stale} GB</div>'
            f'<div style="font-size:11.5px;color:{T["ink3"]};font-variant-numeric:tabular-nums">of {total} GB</div></div></div>'
        )

    builds = panel(
        phead("Build folders", "57.6 of 104.2 GB selected", "folder", tone="accent", sub=swatch("safe", 9) + "untouched for 30 days")
        + buildrow("target", "Rust &middot; 10 projects", 22.9, 39.6)
        + buildrow("node_modules", "Node &middot; 180 folders", 22.4, 36.4)
        + buildrow("build, dist", "Mixed &middot; 103 folders", 5.2, 15.8)
        + buildrow(".venv", "Python &middot; 43 environments", 7.1, 12.4),
        extra=col,
    )
    ai = panel(
        phead("AI tools", "1.9 of 17.4 GB selected", "chip", tone="accent")
        + devrow("on", "Agent caches and logs", "runtimes, update leftovers, logs", "1.9 GB")
        + devrow("off", "Model downloads", "~/.cache/huggingface", "1.6 GB")
        + devrow("off", "Session history", "~/.claude ~/.codex ~/.gemini", "13.9 GB", tag=pill("Holds data", "amber")),
        extra=col,
    )
    grid = (
        f'<div style="display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:14px;flex-grow:1;min-height:0;align-content:start">'
        f'<div style="{col};gap:14px;min-width:0">{packages}{containers}</div>'
        f'<div style="{col};gap:14px;min-width:0">{xcode}{builds}{ai}</div></div>'
    )
    body = (
        summary("267.8 GB", "found in 5 areas under your home folder. 164.7 GB of it is selected.")
        + grid
        + footer_bar("Every row shows the folder or the exact command Sauber runs. Nothing here holds your own work.", btn("Clean 164.7 GB", "primary", size="l", href="Done.dc.html"))
    )
    tools = seg([("Stale only", None, True, None), ("Everything", None, False, None)], "What to select") + btn("Rescan", "glass", "refresh", href="Scanning.dc.html")
    return window("dev", "Developer", body, tools)


# ------------------------------------------------------------------ Large & Old Files
def filt(label):
    return (
        f'<button class="btn" type="button" style="display:inline-flex;align-items:center;gap:6px;height:28px;padding:0 10px 0 12px;border-radius:14px;'
        f'font-size:12.5px;font-weight:500;background:{T["glass"]};border:1px solid {T["glassLine"]};color:{T["ink"]}">{label}'
        f'<span style="color:{T["ink3"]};display:flex">{icon("chevdown", 12, sw=1.9)}</span></button>'
    )


def preview_box(ico, caption):
    return (
        f'<div style="aspect-ratio:16 / 10;border-radius:10px;background:{T["well"]};border:1px solid {T["line"]};display:flex;flex-direction:column;'
        f'align-items:center;justify-content:center;gap:8px;color:{T["ink3"]}">{icon(ico, 34, sw=1.2)}<span style="font-size:11.5px">{caption}</span></div>'
    )


def large_files():
    data = [
        ("on", "ubuntu-26.04-desktop-arm64.iso", "~/Downloads", "Disk image", "3 Mar 2025", "5.9 GB", True),
        ("on", "Screen Recording 2025-02-11.mov", "~/Movies", "Video", "11 Feb 2025", "4.2 GB", False),
        ("off", "archive-2024-11.tar.gz", "~/Documents/Archive", "Archive", "2 Dec 2024", "3.1 GB", False),
        ("on", "Xcode_26.1.xip", "~/Downloads", "Archive", "19 Nov 2025", "2.8 GB", False),
        ("off", "render-final-v3.mp4", "~/Movies/Exports", "Video", "8 Jan 2025", "1.9 GB", False),
        ("off", "db-dump-2025-01.sql", "~/Documents/Backups", "Database dump", "30 Jan 2025", "1.6 GB", False),
        ("off", "field-photos-raw.zip", "~/Documents", "Archive", "14 Jun 2025", "1.4 GB", False),
        ("off", "sample-library.dmg", "~/Downloads", "Disk image", "22 Aug 2025", "1.2 GB", False),
        ("off", "keynote-recording.mov", "~/Movies", "Video", "5 Sep 2025", "1.1 GB", False),
        ("off", "customer-interviews.zip", "~/Documents", "Archive", "17 Oct 2025", "1.0 GB", False),
        ("off", "old-vm-snapshot.qcow2", "~/Documents/VMs", "Disk image", "1 Dec 2025", "1.0 GB", False),
    ]
    rows = [
        ([check(st, f"Select {n}"), two_line(n, p), num(k), num(d), num(s, sel)], sel)
        for st, n, p, k, d, s, sel in data
    ]
    tbl = table(
        [("", 6, "left"), ("Name", 44, "left"), ("Kind", 17, "left"), ("Last opened", 18, "left"), ("Size", 15, "right")],
        rows, 46, rowhead=1,
    )
    filters = (
        f'<div style="display:flex;align-items:center;gap:8px;height:48px;padding:0 12px;flex-shrink:0">{filt("Over 1 GB")}{filt("Unopened for 1 year")}{filt("All kinds")}'
        f'<div style="flex-grow:1"></div><span style="font-size:12px;color:{T["ink3"]}">41 files &middot; largest first</span></div>'
    )
    main = panel(filters + f'<div style="padding:0 4px 4px">{tbl}</div>', extra="display:flex;flex-direction:column;min-height:0;overflow:hidden")
    insp = inspector(
        preview_box("drive", "Disk image")
        + f'<div><div style="font-size:14px;font-weight:600;overflow-wrap:anywhere">ubuntu-26.04-desktop-arm64.iso</div>'
        + f'<div style="font-family:{MONO};font-size:11px;color:{T["ink3"]};margin-top:4px">~/Downloads</div></div>',
        kv([("Size", "5.9 GB"), ("Created", "3 Mar 2025"), ("Last opened", "3 Mar 2025"), ("Downloaded from", "releases.ubuntu.com")])
        + rule()
        + note_block("Sauber's read", "An installer image you used once. It can be downloaded again, so this is one of the easier calls."),
        btn("Quick Look", "glass", "eye", fit=True) + btn("Reveal", "glass", "reveal", fit=True),
    )
    body = (
        summary("22.4 GB", "in 41 files over 1 GB that you have not opened for a year. Nothing here is selected for you.")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1fr) 264px;gap:14px;flex-grow:1;min-height:0">{main}{insp}</div>'
        + footer_bar("3 files selected &middot; 12.9 GB. They go to the Trash, so you can put them back.", btn("Move 3 to Trash", "primary", "trash", size="l"))
    )
    return window("large", "Large &amp; Old Files", body, search("Search files") + btn("Rescan", "glass", "refresh", href="Scanning.dc.html"))


# ------------------------------------------------------------------ Duplicates
def duplicates():
    data = [
        ("design-review.mov", "Video", "2", "412 MB", "412 MB", True),
        ("dataset-2025.parquet", "Data", "2", "388 MB", "388 MB", False),
        ("node-v24.2.0.pkg", "Installer", "3", "82 MB", "164 MB", False),
        ("site-photos-march.zip", "Archive", "2", "151 MB", "151 MB", False),
        ("brand-assets.sketch", "Design file", "4", "44 MB", "132 MB", False),
        ("quarterly-report.pdf", "PDF", "5", "18 MB", "72 MB", False),
        ("onboarding-deck.key", "Presentation", "2", "38 MB", "38 MB", False),
        ("IMG_4821.HEIC", "Photo", "3", "6.1 MB", "12.2 MB", False),
        ("invoice-template.docx", "Document", "6", "1.2 MB", "6 MB", False),
        ("78 more sets", "", "", "", "1.7 GB", False),
    ]
    rows = [
        ([check("on", f"Include {n}"), clip(n, T["ink"], 12.5, 500), num(k), num(c), num(e), num(r, sel)], sel)
        for n, k, c, e, r, sel in data
    ]
    tbl = table(
        [("", 6, "left"), ("File", 38, "left"), ("Kind", 16, "left"), ("Copies", 11, "right"), ("Each", 13, "right"), ("Frees", 16, "right")],
        rows, 42, rowhead=1,
    )
    main = panel(
        phead("87 sets of identical files", "212 files", sub="Compared byte for byte") + f'<div style="padding:0 4px 4px">{tbl}</div>',
        extra="display:flex;flex-direction:column;min-height:0;overflow:hidden",
    )

    def copy(path, when, keep):
        tagp = pill("Kept", "accent", "check") if keep else pill("To Trash", "neutral")
        return (
            f'<div style="display:flex;align-items:center;gap:10px;padding:9px 10px;border-radius:10px;background:{T["panel2"]}">'
            f'{check("off" if keep else "on", "Remove this copy")}'
            f'<div style="flex-grow:1;min-width:0"><div style="font-family:{MONO};font-size:11px;color:{T["ink"]};line-height:1.45">{wb(path)}</div>'
            f'<div style="font-size:11.5px;color:{T["ink3"]}">{when}</div></div>{tagp}</div>'
        )

    insp = inspector(
        preview_box("play", "Video &middot; 1 min 52 s")
        + f'<div><div style="font-size:14px;font-weight:600">design-review.mov</div><div style="font-size:12px;color:{T["ink3"]}">2 identical copies &middot; 412 MB each</div></div>',
        f'<div style="display:flex;flex-direction:column;gap:6px">{copy("~/Documents/Reviews/design-review.mov", "Created 4 Mar 2025 &middot; oldest", True)}'
        f'{copy("~/Downloads/design-review.mov", "Created 4 Mar 2025, 2 hours later", False)}</div>',
        btn("Quick Look", "glass", "eye", fit=True) + btn("Swap", "glass", fit=True),
    )
    body = (
        summary("3.1 GB", "in copies you do not need. One copy of every file always stays.")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:14px;flex-grow:1;min-height:0">{main}{insp}</div>'
        + footer_bar("125 copies selected &middot; 3.1 GB. They go to the Trash.", filt("Keep the oldest copy") + btn("Move 125 to Trash", "primary", "trash", size="l"))
    )
    tools = seg([("Exact copies", "87", True, None), ("Similar photos", "12", False, None)], "Kind of match") + btn("Rescan", "glass", "refresh", href="Scanning.dc.html")
    return window("dupes", "Duplicates", body, tools)
