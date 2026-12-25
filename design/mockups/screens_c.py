"""Manage: Applications, Startup Items, Maintenance."""
from kit import *  # noqa: F401,F403
from screens_b import summary, phead, two_line, num, note_block, rule, inspector, insp_head, filt


def appcell(letters, name, sub, tone=0):
    return (
        f'<div style="display:flex;align-items:center;gap:10px;min-width:0">{appicon(letters, 28, tone)}'
        f'<div style="min-width:0;display:flex;flex-direction:column;gap:1px">{clip(name, T["ink"], 12.5, 500)}{clip(sub, T["ink3"], 11.5)}</div></div>'
    )


def part(state, name, path, size, tag=""):
    return (
        f'<div style="display:flex;align-items:center;gap:10px;min-height:40px;padding:5px 0">'
        f'{check(state, f"Remove {name}")}'
        f'<div style="flex-grow:1;min-width:0"><div style="font-weight:500">{name}</div>{clip(path, T["ink3"], 11, None, MONO)}</div>'
        f'{tag}<span style="font-variant-numeric:tabular-nums;color:{T["ink2"]};white-space:nowrap">{size}</span></div>'
    )


# ------------------------------------------------------------------ Applications
def applications():
    data = [
        ("off", "Xc", "Xcode", "27.2 &middot; Apple", "Today", "", "70.3 GB", False, 0),
        ("on", "iM", "iMovie", "10.5 &middot; Apple", "14 months ago", pill("Unused", "amber"), "6.4 GB", True, 1),
        ("off", "Ch", "Google Chrome", "143.0 &middot; Google", "Today", pill("Update", "accent"), "3.3 GB", False, 2),
        ("off", "Cg", "ChatGPT", "1.2026.340 &middot; OpenAI", "Yesterday", "", "2.1 GB", False, 3),
        ("on", "Gb", "GarageBand", "10.5 &middot; Apple", "Never", pill("Unused", "amber"), "1.9 GB", False, 0),
        ("off", "Bl", "Blender", "5.0 &middot; Blender Foundation", "3 weeks ago", pill("Update", "accent"), "1.6 GB", False, 1),
        ("off", "Wa", "WhatsApp", "26.48 &middot; WhatsApp", "Today", "", "1.2 GB", False, 2),
        ("off", "Ke", "Keynote", "15.1 &middot; Apple", "2 months ago", pill("Update", "accent"), "0.9 GB", False, 3),
        ("off", "St", "Stats", "3.1 &middot; Serhiy Mytrovtsiy", "Today", "", "0.1 GB", False, 0),
    ]
    rows = [
        ([check(st, f"Select {n}"), appcell(l, n, v, tone), num(d), tag, num(s, sel)], sel)
        for st, l, n, v, d, tag, s, sel, tone in data
    ]
    tbl = table(
        [("", 6, "left"), ("App", 42, "left"), ("Last opened", 19, "left"), ("Status", 15, "left"), ("With data", 18, "right")],
        rows, 48, rowhead=1,
    )
    main = panel(
        phead("All apps", "64 apps &middot; largest first") + f'<div style="padding:0 4px 4px">{tbl}</div>',
        extra="display:flex;flex-direction:column;min-height:0;overflow:hidden",
    )
    parts = (
        part("on", "iMovie.app", "/Applications", "3.8 GB")
        + part("on", "App data", "~/Library/Containers/com.apple.iMovieApp", "412 MB")
        + part("on", "Caches", "~/Library/Caches/com.apple.iMovieApp", "96 MB")
        + part("on", "Preferences", "~/Library/Preferences", "24 KB")
        + part("off", "iMovie Library", "~/Movies", "2.1 GB", pill("Your files", "amber"))
    )
    insp = inspector(
        f'<div style="display:flex;align-items:center;gap:12px">{appicon("iM", 44, 1)}<div><div style="font-size:15px;font-weight:600">iMovie</div>'
        f'<div style="font-size:12px;color:{T["ink3"]}">10.5 &middot; Apple &middot; Mac App Store</div></div></div>',
        kv([("Last opened", "Oct 2025"), ("Installed", "Sep 2024")])
        + rule()
        + f'<div style="display:flex;flex-direction:column">{eyebrow("What goes")}<div style="margin-top:4px">{parts}</div></div>',
        btn("Reset", "glass", fit=True) + btn("Uninstall", "danger", "trash", fit=True),
    )
    body = (
        summary("64 apps", "using 96.2 GB with their data. 2 have not been opened in 6 months; 6 have updates.")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:14px;flex-grow:1;min-height:0">{main}{insp}</div>'
        + footer_bar("2 apps selected &middot; 6.2 GB. Apps and their data go to the Trash; your own files stay.", btn("Uninstall 2 Apps", "primary", "trash", size="l"))
    )
    tools = (
        seg([("All", "64", True, None), ("Unused", "2", False, None), ("Leftovers", "5", False, None), ("Updates", "6", False, None)], "Filter apps")
        + search("Search apps", 170)
    )
    return window("apps", "Applications", body, tools)


# ------------------------------------------------------------------ Startup Items
def startup():
    def item(letters, name, dev, kind, added, on, sel=False, tag="", tone=0):
        return (
            [appcell(letters, name, dev, tone), f'<div style="display:flex;align-items:center;gap:8px">{num(kind)}{tag}</div>', num(added),
             f'<div style="display:flex;justify-content:flex-end">{switch(on, f"Allow {name}")}</div>'],
            sel,
        )

    cols = [("Item", 43, "left"), ("Kind", 28, "left"), ("Added", 15, "left"), ("Allowed", 14, "right")]
    login = table(cols, [
        item("St", "Stats", "Serhiy Mytrovtsiy", "Login item", "Mar 2025", True),
        item("Ts", "Tailscale", "Tailscale Inc.", "Login item", "Nov 2024", True, tone=1),
        item("Cg", "ChatGPT", "OpenAI", "Login item", "Jun 2025", True, tone=2),
        item("Wa", "WhatsApp", "WhatsApp Inc.", "Login item", "Jan 2025", False, tone=3),
    ], 44, rowhead=0)
    back = table(cols, [
        item("bs", "backup-sync", "Unsigned shell script", "Launch agent", "12 Dec", True, True, pill("New", "amber"), 3),
        item("Sp", "Seat Planner Helper", "Northfield Software", "Launch daemon", "20 Dec", True, False, pill("New", "amber"), 2),
        item("Gu", "Google Updater", "Google LLC", "Launch agent", "Feb 2025", True, tone=1),
        item("Pg", "postgresql@17", "Homebrew service", "Launch agent", "May 2025", True, tone=0),
        item("Co", "Colima (default)", "Homebrew service", "Launch agent", "Aug 2025", True, tone=1),
        item("Ar", "GitHub Actions runner", "GitHub", "Launch agent", "Sep 2025", True, tone=2),
    ], 44, rowhead=0)
    main = panel(
        phead("Opens at login", "4 items") + f'<div style="padding:0 4px">{login}</div>'
        + f'<div style="border-top:1px solid {T["line"]};margin-top:4px">{phead("Runs in the background", "10 items &middot; 4 more below")}</div>'
        + f'<div style="padding:0 4px 4px">{back}</div>',
        extra="display:flex;flex-direction:column;min-height:0;overflow:hidden",
    )
    insp = inspector(
        insp_head("warn", "backup-sync", "Launch agent &middot; unsigned", "~/Library/LaunchAgents/local.backup-sync.plist", "amber"),
        kv([("Runs", mono("/bin/zsh ~/bin/backup-sync.sh", T["ink"], 11)), ("When", "Every 30 minutes"), ("Added", "12 Dec 2026"), ("Signed by", "No one"), ("Last exit", "0, 14 minutes ago")])
        + rule()
        + note_block("Sauber's read", "A script on a timer, added two weeks ago. Unsigned is normal for something you wrote yourself. If you do not recognise it, turn it off and look at the script before removing it."),
        btn("Reveal", "glass", "reveal", fit=True) + btn("Remove", "danger", "trash", fit=True),
    )
    body = (
        summary("14 items", "start on their own. 4 open at login, 10 run in the background, and 2 are new since the last scan.")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:14px;flex-grow:1;min-height:0">{main}{insp}</div>'
        + footer_bar("Turning an item off keeps the app installed. It only stops starting on its own.", "")
    )
    return window("startup", "Startup Items", body, search("Search items", 180))


# ------------------------------------------------------------------ Maintenance
def task(first, ico, title, text, meta, admin=False, tone="neutral", cta="Run"):
    top = "" if first else f"border-top:1px solid {T['line']};"
    lock = f'<span style="color:{T["ink3"]};display:flex">{icon("lock", 14, label="Needs your password")}</span>' if admin else ""
    return (
        f'<div class="row" style="{top}display:flex;align-items:center;gap:14px;min-height:74px;padding:10px 14px">'
        f'{icontile(ico, 34, tone)}'
        f'<div style="flex-grow:1;min-width:0;display:flex;flex-direction:column;gap:2px"><div style="display:flex;align-items:center;gap:7px"><span style="font-size:13.5px;font-weight:600">{title}</span>{lock}</div>'
        f'<p style="font-size:12.5px;color:{T["ink2"]};text-wrap:pretty">{text}</p></div>'
        f'<span style="font-size:12px;color:{T["ink3"]};white-space:nowrap;text-align:right;flex-shrink:0;width:150px">{meta}</span>'
        f'{btn(cta, "accentghost" if tone == "accent" else "glass", "play")}</div>'
    )


def setrow(first, title, text, control):
    top = "" if first else f"border-top:1px solid {T['line']};"
    t = f'<div style="font-size:12px;color:{T["ink3"]}">{text}</div>' if text else ""
    return (
        f'<div style="{top}display:flex;align-items:center;gap:12px;min-height:52px;padding:8px 14px">'
        f'<div style="flex-grow:1;min-width:0"><div style="font-weight:500">{title}</div>{t}</div>{control}</div>'
    )


def maintenance():
    tasks = panel(
        task(True, "clock", "Thin local snapshots", "3 Time Machine snapshots hold 21.5 GB. macOS drops them within a day; this returns the space now.", "Frees up to 21.5 GB", True, "accent")
        + task(False, "globe", "Flush DNS cache", "For when a site that works everywhere else will not load here.", "Never run", True)
        + task(False, "search", "Reindex Spotlight", "For when search misses files you know exist. Rebuilding runs in the background and can take hours.", "Last run 4 months ago", True)
        + task(False, "folder", "Reset home folder permissions", "For when apps cannot save into folders you own.", "Never run", True)
        + task(False, "drive", "Verify startup disk", "A read-only First Aid check of Macintosh HD. The Mac pauses briefly while it runs.", "No errors, 2 months ago", True)
        + task(False, "eye", "Reset Quick Look cache", "For when previews or thumbnails are blank or out of date.", "Never run"),
        extra="display:flex;flex-direction:column",
    )
    routine = panel(
        phead("Routine", "", "cal")
        + setrow(False, "Scan every week", "Sundays at 10:00", switch(False, "Scan every week"))
        + setrow(False, "After a scheduled scan", "", filt("Report only"))
        + setrow(False, "Warn when free space is low", "Below 10% of the disk", switch(True, "Warn when free space is low")),
        extra="display:flex;flex-direction:column",
    )
    helper = panel(
        phead("Helper tool", pill("Installed", "accent", "check"), "lock")
        + f'<p style="padding:0 14px 14px;font-size:12.5px;line-height:1.45;color:{T["ink2"]};text-wrap:pretty">Tasks marked with a lock change system settings, so they run through a small helper that asks for your password once. It does nothing unless Sauber asks.</p>',
        extra="display:flex;flex-direction:column",
    )
    def logrow(when, what, result):
        return ([num(when), f'<span style="font-weight:500;white-space:nowrap">{what}</span>', num(result)], False)

    logt = table(
        [("When", 20, "left"), ("What", 36, "left"), ("Result", 44, "right")],
        [logrow("Today, 09:41", "Scan", "183.3 GB safe to clear"), logrow("18 Dec", "Clean", "41.6 GB cleared, 388 items"), logrow("24 Oct", "Verify startup disk", "No errors")],
        36, rowhead=1, head=False,
    )
    log = panel(
        phead("Recent activity", "Kept for 30 days", "doc") + f'<div style="padding:0 4px 4px;border-top:1px solid {T["line"]}">{logt}</div>',
        extra="display:flex;flex-direction:column",
    )
    body = (
        summary("6 tasks", "that macOS will not run for you. None is needed often; each says when it helps.")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:14px;flex-grow:1;min-height:0;align-content:start"><div style="display:flex;flex-direction:column;gap:14px;min-width:0">{tasks}{log}</div>'
        + f'<div style="display:flex;flex-direction:column;gap:14px">{routine}{helper}</div></div>'
        + footer_bar("Sauber leaves out tasks that no longer do anything on current macOS, such as periodic scripts and cache rebuilds.", "")
    )
    return window("maint", "Maintenance", body, "")
