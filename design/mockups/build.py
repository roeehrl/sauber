#!/usr/bin/env python3
"""Build the Sauber mockup artboards into ./project."""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import kit
from kit import DARK, LIGHT, page, use
import screens_a as A
import screens_b as B
import screens_c as C
import screens_d as D

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "project")
os.makedirs(OUT, exist_ok=True)

# (file, title, builder, theme, w, h)
# (file, title, builder, theme, w, h, extra css)
SCREENS = [
    ("Main.dc.html", "Overview, scan results", A.overview_results, DARK, kit.W, kit.H, ""),
    ("Ready.dc.html", "Overview, before the first scan", A.overview_ready, DARK, kit.W, kit.H, ""),
    ("Scanning.dc.html", "Overview, scanning", A.overview_scanning, DARK, kit.W, kit.H, A.SCAN_CSS),
    ("Done.dc.html", "Overview, cleaning finished", A.overview_done, DARK, kit.W, kit.H, ""),
    ("SystemJunk.dc.html", "System Junk, review", B.system_junk, DARK, kit.W, kit.H, ""),
    ("Developer.dc.html", "Developer", B.developer, DARK, kit.W, kit.H, ""),
    ("LargeFiles.dc.html", "Large and Old Files", B.large_files, DARK, kit.W, kit.H, ""),
    ("Duplicates.dc.html", "Duplicates", B.duplicates, DARK, kit.W, kit.H, ""),
    ("Applications.dc.html", "Applications", C.applications, DARK, kit.W, kit.H, ""),
    ("Startup.dc.html", "Startup Items", C.startup, DARK, kit.W, kit.H, ""),
    ("Maintenance.dc.html", "Maintenance", C.maintenance, DARK, kit.W, kit.H, ""),
    ("DiskMap.dc.html", "Disk Map", D.disk_map, DARK, kit.W, kit.H, ""),
    ("Protection.dc.html", "Protection", D.protection, DARK, kit.W, kit.H, ""),
    ("Onboarding.dc.html", "First run, Full Disk Access", D.onboarding, DARK, kit.W, kit.H, ""),
    ("Light.dc.html", "Overview in light appearance", lambda: A.overview_results("lt"), LIGHT, kit.W, kit.H, ""),
    ("MenuBar.dc.html", "Menu bar", D.menubar, DARK, D.MENU_W, D.MENU_H, ""),
    ("Settings.dc.html", "Settings", D.settings, DARK, D.SET_W, D.SET_H, ""),
    ("Identity.dc.html", "Icon and identity", D.identity, DARK, kit.W, kit.H, ""),
    ("Updates.dc.html", "Settings, an update is available", lambda: D.updates("available"), DARK, D.SET_W, D.SET_H, ""),
    ("UpdateInstalling.dc.html", "Settings, installing an update", lambda: D.updates("installing"), DARK, D.SET_W, D.SET_H, A.SCAN_CSS),
    ("UpdateDone.dc.html", "Settings, updated", lambda: D.updates("done"), DARK, D.SET_W, D.SET_H, ""),
]


TITLES = {
    "Onboarding.dc.html": "First run", "Ready.dc.html": "Before a scan", "Scanning.dc.html": "Scanning",
    "Main.dc.html": "Scan results", "Done.dc.html": "Cleaned",
    "SystemJunk.dc.html": "System Junk", "Developer.dc.html": "Developer", "LargeFiles.dc.html": "Large & Old Files", "Duplicates.dc.html": "Duplicates",
    "DiskMap.dc.html": "Disk Map", "Protection.dc.html": "Protection",
    "Applications.dc.html": "Applications", "Startup.dc.html": "Startup Items", "Maintenance.dc.html": "Maintenance",
    "Light.dc.html": "Light appearance", "MenuBar.dc.html": "Menu bar", "Settings.dc.html": "Settings", "Identity.dc.html": "Icon and identity",
    "Updates.dc.html": "Available", "UpdateInstalling.dc.html": "Installing", "UpdateDone.dc.html": "Updated",
}
# Rows of groups. Each group gets one title above it.
LAYOUT = [
    [("t_overview", "Overview: first run and scan flow", ["Onboarding", "Ready", "Scanning", "Main", "Done"])],
    [("t_clean", "Clean", ["SystemJunk", "Developer", "LargeFiles", "Duplicates"]), ("t_inspect", "Inspect", ["DiskMap", "Protection"])],
    [("t_manage", "Manage", ["Applications", "Startup", "Maintenance"]), ("t_around", "Around the app", ["Light", "MenuBar", "Settings", "Identity"])],
    [("t_updates", "Updates", ["Updates", "UpdateInstalling", "UpdateDone"])],
]
STATIC = {"Identity.dc.html"}
RADIUS = {"MenuBar.dc.html": 14, "Identity.dc.html": 14}
FRAME_GAP, GROUP_GAP, TITLE_UP, ROW_GAP = 80, 320, 480, 720


def canvas():
    import datetime
    sizes = {name: (w, h) for name, _, _, _, w, h, _ in SCREENS}
    path = os.path.join(OUT, "canvas.json")
    created = None
    if os.path.exists(path):
        try:
            created = json.load(open(path)).get("createdOnFiles")
        except Exception:
            created = None
    if not created:
        created = {"v": 1, "at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
    boards, notes, order = {}, {}, []
    y = 0
    for row in LAYOUT:
        x, row_h = 0, 0
        for nid, title, names in row:
            x0 = x
            for n in names:
                f = n + ".dc.html"
                w, h = sizes[f]
                entry = {"x": x, "y": y, "w": w, "h": h, "title": TITLES[f], "radius": RADIUS.get(f, 20)}
                if f not in STATIC:
                    entry["is_interactive"] = True
                boards[f] = entry
                order.append(f)
                x += w + FRAME_GAP
                row_h = max(row_h, h)
            notes[nid] = {"x": x0, "y": y - TITLE_UP, "text": title, "kind": "title1", "maxW": x - FRAME_GAP - x0}
            x += GROUP_GAP - FRAME_GAP
        y += row_h + ROW_GAP
    order = ["Main.dc.html"] + [f for f in order if f != "Main.dc.html"]
    assert set(order) == set(sizes), set(sizes) ^ set(order)
    doc = {
        "v": 3,
        "createdOnFiles": created,
        "title": "Sauber GUI mockups",
        "launch": {"view": "canvas"},
        "pages": [],
        "boards": boards,
        "order": order,
        "notes": notes,
        "designSystems": [],
    }
    with open(path, "w") as f:
        json.dump(doc, f, indent=1)
    print(f"canvas.json: {len(boards)} boards, {len(notes)} titles")


def main():
    for name, title, fn, theme, w, h, extra in SCREENS:
        use(theme)
        html = page(f"Sauber: {title}", fn(), w, h, extra)
        with open(os.path.join(OUT, name), "w") as f:
            f.write(html)
        print(f"{name:28s} {len(html):7,d} chars")
    canvas()


if __name__ == "__main__":
    main()
