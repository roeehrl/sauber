"""Shared design kit for the Sauber mockups: tokens, icons, atoms, window shell.

Every screen is emitted as a static, self-contained artboard file so it can be
previewed in a plain browser as well as on the design canvas.
"""

W, H = 1280, 820
SIDE_W = 228

FONT = "-apple-system, BlinkMacSystemFont, 'SF Pro Text', Inter, system-ui, sans-serif"
MONO = "ui-monospace, 'SF Mono', Menlo, Consolas, monospace"

DARK = dict(
    name="dark",
    bg="#101214", side="rgba(255,255,255,0.045)", sideLine="rgba(255,255,255,0.08)",
    panel="#17191C", panel2="#1E2125", well="#0B0D0E",
    line="rgba(255,255,255,0.075)", line2="rgba(255,255,255,0.14)",
    ink="#F1F3F4", ink2="#B5BCC3", ink3="#8D959E",
    accent="#3EDDB8", accentInk="#05251E", accentText="#3EDDB8", mark="#3EDDB8",
    accentSoft="rgba(62,221,184,0.13)", accentLine="rgba(62,221,184,0.55)",
    keep="#3A4149", keep2="#4B535C", keep3="#5D6670", keep4="#2C3238", free="rgba(255,255,255,0.07)",
    amber="#F0B24C", amberSoft="rgba(240,178,76,0.13)",
    red="#FF7A6B", redSoft="rgba(255,122,107,0.13)",
    hover="rgba(255,255,255,0.05)", navActive="rgba(255,255,255,0.09)",
    glass="rgba(255,255,255,0.07)", glassLine="rgba(255,255,255,0.10)", glassOn="rgba(255,255,255,0.15)",
    checkOff="rgba(255,255,255,0.07)", checkLine="rgba(255,255,255,0.22)",
    knob="#FFFFFF", switchOff="rgba(255,255,255,0.16)",
    scheme="dark",
)

LIGHT = dict(
    name="light",
    bg="#F3F4F6", side="rgba(255,255,255,0.72)", sideLine="rgba(16,24,32,0.07)",
    panel="#FFFFFF", panel2="#F4F6F8", well="#E9ECEF",
    line="rgba(16,24,32,0.09)", line2="rgba(16,24,32,0.17)",
    ink="#14181C", ink2="#48515B", ink3="#616B76",
    accent="#0B7F6D", accentInk="#FFFFFF", accentText="#0A7766", mark="#17B893",
    accentSoft="rgba(23,184,147,0.14)", accentLine="rgba(11,127,109,0.55)",
    keep="#8A949F", keep2="#A1AAB3", keep3="#B7BEC6", keep4="#727C87", free="rgba(16,24,32,0.07)",
    amber="#9A5200", amberSoft="rgba(214,138,20,0.15)",
    red="#B93227", redSoft="rgba(210,60,45,0.12)",
    hover="rgba(16,24,32,0.045)", navActive="rgba(16,24,32,0.075)",
    glass="rgba(255,255,255,0.85)", glassLine="rgba(16,24,32,0.11)", glassOn="rgba(16,24,32,0.09)",
    checkOff="#FFFFFF", checkLine="rgba(16,24,32,0.28)",
    knob="#FFFFFF", switchOff="rgba(16,24,32,0.2)",
    scheme="light",
)

T = dict(DARK)


def use(theme):
    T.clear()
    T.update(theme)


# ---------------------------------------------------------------- icons
ICONS = {
    "download": '<path d="M10 3.2v8.6"/><path d="M6.6 8.6 10 12l3.4-3.4"/><path d="M3.8 13.4v1.4a1.8 1.8 0 0 0 1.8 1.8h8.8a1.8 1.8 0 0 0 1.8-1.8v-1.4"/>',
    "tiles": '<rect x="3" y="3" width="6" height="6" rx="1.6"/><rect x="11" y="3" width="6" height="6" rx="1.6"/><rect x="3" y="11" width="6" height="6" rx="1.6"/><rect x="11" y="11" width="6" height="6" rx="1.6"/>',
    "sparkle": '<path d="M8.5 3.2c.6 3.6 2.2 5.2 5.8 5.8-3.6.6-5.2 2.2-5.8 5.8-.6-3.6-2.2-5.2-5.8-5.8 3.6-.6 5.2-2.2 5.8-5.8z"/><path d="M15.2 12.6c.2 1.3.8 1.9 2.1 2.1-1.3.2-1.9.8-2.1 2.1-.2-1.3-.8-1.9-2.1-2.1 1.3-.2 1.9-.8 2.1-2.1z"/>',
    "code": '<path d="M6.8 6 2.8 10l4 4"/><path d="M13.2 6l4 4-4 4"/><path d="M11.4 4.4 8.6 15.6"/>',
    "archive": '<rect x="2.8" y="4" width="14.4" height="3.6" rx="1.2"/><path d="M4.2 7.6v7a1.6 1.6 0 0 0 1.6 1.6h8.4a1.6 1.6 0 0 0 1.6-1.6v-7"/><path d="M8 11h4"/>',
    "copies": '<rect x="7" y="7" width="10" height="10" rx="2.4"/><path d="M13 4.6A1.6 1.6 0 0 0 11.4 3H4.6A1.6 1.6 0 0 0 3 4.6v6.8A1.6 1.6 0 0 0 4.6 13"/>',
    "window": '<rect x="2.8" y="3.8" width="14.4" height="12.4" rx="2.6"/><path d="M2.8 7.6h14.4"/><path d="M5.6 5.7h.01M7.8 5.7h.01"/>',
    "power": '<path d="M10 2.8v6.4"/><path d="M6 5.2a6.4 6.4 0 1 0 8 0"/>',
    "sliders": '<path d="M3 5.6h7.2M14.8 5.6H17M3 10h2.2M9.8 10H17M3 14.4h8.2M15.8 14.4H17"/><circle cx="12.5" cy="5.6" r="2.1"/><circle cx="7.5" cy="10" r="2.1"/><circle cx="13.5" cy="14.4" r="2.1"/>',
    "treemap": '<rect x="2.8" y="2.8" width="14.4" height="14.4" rx="2.6"/><path d="M9.6 2.8v14.4M9.6 9h7.6M13.4 9v8.2"/>',
    "shield": '<path d="M10 2.6 16 4.9v4.7c0 3.7-2.5 6.4-6 7.8-3.5-1.4-6-4.1-6-7.8V4.9z"/>',
    "shieldcheck": '<path d="M10 2.6 16 4.9v4.7c0 3.7-2.5 6.4-6 7.8-3.5-1.4-6-4.1-6-7.8V4.9z"/><path d="M7.4 9.9l1.9 1.9 3.4-3.7"/>',
    "gear": '<circle cx="10" cy="10" r="6.9" stroke-width="2.4" stroke-dasharray="2.71 2.71" stroke-linecap="butt"/><circle cx="10" cy="10" r="5"/><circle cx="10" cy="10" r="1.9"/>',
    "search": '<circle cx="9" cy="9" r="5.2"/><path d="M13 13l3.6 3.6"/>',
    "chev": '<path d="M7.6 4.8l5.2 5.2-5.2 5.2"/>',
    "chevdown": '<path d="M4.8 7.6l5.2 5.2 5.2-5.2"/>',
    "check": '<path d="M4.4 10.6l3.6 3.6 7.6-8.4"/>',
    "dash": '<path d="M5.4 10h9.2"/>',
    "refresh": '<path d="M16.2 10a6.2 6.2 0 1 1-2-4.6"/><path d="M16.4 3.4v3.6h-3.6"/>',
    "reveal": '<path d="M8.4 4.2H5.6A1.6 1.6 0 0 0 4 5.8v8.6A1.6 1.6 0 0 0 5.6 16h8.6a1.6 1.6 0 0 0 1.6-1.6v-2.8"/><path d="M11.4 4h4.6v4.6"/><path d="M16 4l-6.6 6.6"/>',
    "info": '<circle cx="10" cy="10" r="7.2"/><path d="M10 9.2v4.4"/><path d="M10 6.5h.01"/>',
    "warn": '<path d="M10 3.4 17.2 16H2.8z"/><path d="M10 8.4v3.4"/><path d="M10 13.9h.01"/>',
    "lock": '<rect x="4.4" y="8.8" width="11.2" height="8.2" rx="2.2"/><path d="M7 8.8V6.4a3 3 0 0 1 6 0v2.4"/>',
    "trash": '<path d="M3.8 5.8h12.4"/><path d="M7.8 5.8V4.2h4.4v1.6"/><path d="M5.2 5.8l.7 9.7A1.6 1.6 0 0 0 7.5 17h5a1.6 1.6 0 0 0 1.6-1.5l.7-9.7"/>',
    "folder": '<path d="M2.8 6.2a1.6 1.6 0 0 1 1.6-1.6h3.2l1.7 1.9h6.3a1.6 1.6 0 0 1 1.6 1.6v6.5a1.6 1.6 0 0 1-1.6 1.6H4.4a1.6 1.6 0 0 1-1.6-1.6z"/>',
    "doc": '<path d="M5.8 2.8h5.6l3.6 3.6v9.2a1.6 1.6 0 0 1-1.6 1.6H5.8a1.6 1.6 0 0 1-1.6-1.6V4.4a1.6 1.6 0 0 1 1.6-1.6z"/><path d="M11.2 2.8v3.8H15"/>',
    "clock": '<circle cx="10" cy="10" r="7.2"/><path d="M10 5.8v4.4l2.9 1.7"/>',
    "box": '<path d="M10 2.6l6.4 3.5v7.8L10 17.4l-6.4-3.5V6.1z"/><path d="M3.6 6.1 10 9.6l6.4-3.5"/><path d="M10 9.6v7.8"/>',
    "layers": '<path d="M10 2.8l7.2 3.6L10 10 2.8 6.4z"/><path d="M2.8 10l7.2 3.6 7.2-3.6"/><path d="M2.8 13.6l7.2 3.6 7.2-3.6"/>',
    "phone": '<rect x="5.6" y="2.4" width="8.8" height="15.2" rx="2.4"/><path d="M8.8 15h2.4"/>',
    "hammer": '<path d="M11.2 5.2 4 12.4a1.5 1.5 0 0 0 0 2.1l1.5 1.5a1.5 1.5 0 0 0 2.1 0l7.2-7.2"/><path d="M10 4l3-1.6 4.6 4.6-1.6 3z"/>',
    "chip": '<rect x="5" y="5" width="10" height="10" rx="2.2"/><path d="M8 2.6V5M12 2.6V5M8 15v2.4M12 15v2.4M2.6 8H5M2.6 12H5M15 8h2.4M15 12h2.4"/>',
    "memory": '<rect x="2.6" y="5.4" width="14.8" height="8" rx="1.8"/><path d="M6 8.2v2.4M9 8.2v2.4M12 8.2v2.4"/><path d="M5 13.4v2M8.4 13.4v2M11.6 13.4v2M15 13.4v2"/>',
    "battery": '<rect x="2.6" y="6" width="13" height="8" rx="2.2"/><path d="M17.6 8.6v2.8"/><rect x="4.6" y="8" width="6.4" height="4" rx="0.9" fill="currentColor" stroke="none"/>',
    "net": '<path d="M6.4 16V4.6M3.4 7.6l3-3 3 3"/><path d="M13.6 4v11.4M10.6 12.4l3 3 3-3"/>',
    "play": '<path d="M7 4.6v10.8l8.6-5.4z"/>',
    "stop": '<rect x="5.4" y="5.4" width="9.2" height="9.2" rx="2"/>',
    "dots": '<path d="M5 10h.01M10 10h.01M15 10h.01" stroke-width="2.4"/>',
    "eye": '<path d="M2.4 10s2.8-5.2 7.6-5.2S17.6 10 17.6 10s-2.8 5.2-7.6 5.2S2.4 10 2.4 10z"/><circle cx="10" cy="10" r="2.3"/>',
    "globe": '<circle cx="10" cy="10" r="7.2"/><path d="M2.8 10h14.4"/><path d="M10 2.8c2.2 2 3.2 4.4 3.2 7.2s-1 5.2-3.2 7.2c-2.2-2-3.2-4.4-3.2-7.2s1-5.2 3.2-7.2z"/>',
    "bolt": '<path d="M11 2.6 4.8 11h4.3l-.9 6.4L14.8 9h-4.5z"/>',
    "cal": '<rect x="3" y="4.2" width="14" height="12.8" rx="2.4"/><path d="M3 8.2h14M6.8 2.8v2.8M13.2 2.8v2.8"/>',
    "x": '<path d="M5.2 5.2l9.6 9.6M14.8 5.2l-9.6 9.6"/>',
    "arrow": '<path d="M3.6 10h12.4"/><path d="M11.2 5.2 16 10l-4.8 4.8"/>',
    "drive": '<rect x="2.8" y="4.6" width="14.4" height="10.8" rx="2.6"/><path d="M2.8 11.4h14.4"/><path d="M14 13.4h.01"/>',
    "plus": '<path d="M10 4.4v11.2M4.4 10h11.2"/>',
    "filter": '<path d="M3.2 5.2h13.6M5.8 10h8.4M8.4 14.8h3.2"/>',
    "bug": '<rect x="6.4" y="6.4" width="7.2" height="9.6" rx="3.6"/><path d="M8 6.4a2 2 0 0 1 4 0"/><path d="M6.4 9.4H3.4M16.6 9.4h-3M6.4 13H3.6M16.4 13h-2.8M5 5l1.8 1.8M15 5l-1.8 1.8"/>',
    "camera": '<rect x="2.8" y="5.6" width="14.4" height="10.4" rx="2.4"/><path d="M7.2 5.6 8.2 3.8h3.6l1 1.8"/><circle cx="10" cy="10.8" r="2.7"/>',
    "mic": '<rect x="7.4" y="2.6" width="5.2" height="9" rx="2.6"/><path d="M4.8 9.6a5.2 5.2 0 0 0 10.4 0M10 14.8v2.6"/>',
    "screen": '<rect x="2.8" y="3.8" width="14.4" height="9.8" rx="2"/><path d="M7 16.6h6M10 13.6v3"/>',
    "cloud": '<path d="M6 15.2a3.6 3.6 0 0 1-.5-7.2 4.8 4.8 0 0 1 9.2 1.2 3 3 0 0 1-.5 6z"/>',
    "undo": '<path d="M4 8h8a4.2 4.2 0 0 1 0 8.4H8.4"/><path d="M7.2 4.8 4 8l3.2 3.2"/>',
    "pin": '<path d="M10 17.2s5.2-4.6 5.2-8.6a5.2 5.2 0 0 0-10.4 0c0 4 5.2 8.6 5.2 8.6z"/><circle cx="10" cy="8.6" r="1.9"/>',
    "key": '<circle cx="6.6" cy="13.4" r="3.4"/><path d="M9.2 11 16.4 3.8M13.4 6.8l2.2 2.2"/>',
}


def icon(name, size=18, color=None, sw=1.6, label=None):
    style = "flex-shrink:0;display:block"
    if color:
        style += f";color:{color}"
    a11y = f'role="img" aria-label="{label}"' if label else 'aria-hidden="true"'
    return (
        f'<svg {a11y} width="{size}" height="{size}" viewBox="0 0 20 20" fill="none" '
        f'stroke="currentColor" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round" '
        f'style="{style}">{ICONS[name]}</svg>'
    )


# ---------------------------------------------------------------- atoms
def check(state="on", label="Include", size=16):
    """Checkbox drawn on a real input: on / off / mixed."""
    on = state in ("on", "mixed")
    bg = T["accent"] if on else T["checkOff"]
    border = "transparent" if on else T["checkLine"]
    glyph = ""
    if on:
        glyph = (
            f'<span aria-hidden="true" style="position:absolute;inset:0;display:flex;align-items:center;justify-content:center;color:{T["accentInk"]};pointer-events:none">'
            + icon("check" if state == "on" else "dash", size - 4, sw=2.4)
            + "</span>"
        )
    checked = ' checked="checked"' if on else ""
    return (
        f'<span style="position:relative;display:inline-flex;width:{size}px;height:{size}px;flex-shrink:0">'
        f'<input type="checkbox" aria-label="{label}"{checked} style="appearance:none;-webkit-appearance:none;margin:0;width:{size}px;height:{size}px;border-radius:5px;background:{bg};border:1px solid {border};cursor:pointer">'
        f"{glyph}</span>"
    )


def switch(on=True, label="Toggle"):
    bg = T["accent"] if on else T["switchOff"]
    x = 16 if on else 2
    return (
        f'<button type="button" role="switch" aria-checked="{"true" if on else "false"}" aria-label="{label}" '
        f'style="position:relative;width:36px;height:22px;border-radius:11px;background:{bg};flex-shrink:0">'
        f'<span aria-hidden="true" style="position:absolute;top:2px;left:{x}px;width:18px;height:18px;border-radius:9px;background:{T["knob"]};box-shadow:0 1px 2px rgba(0,0,0,0.35)"></span>'
        f"</button>"
    )


def btn(label, kind="glass", ico=None, size="m", href=None, aria=None, grow=False, trail=None, fit=False):
    h, px, fs, fw = {"s": (26, 11, 12, 500), "m": (30, 14, 12.5, 500), "l": (40, 22, 14, 600)}[size]
    if kind == "primary":
        look = f"background:{T['accent']};color:{T['accentInk']};font-weight:600"
    elif kind == "danger":
        look = f"background:{T['redSoft']};color:{T['red']};border:1px solid {T['redSoft']}"
    elif kind == "ghost":
        look = f"background:transparent;color:{T['ink2']}"
    elif kind == "accentghost":
        look = f"background:{T['accentSoft']};color:{T['accentText']}"
    else:
        look = f"background:{T['glass']};color:{T['ink']};border:1px solid {T['glassLine']}"
    style = (
        f"display:inline-flex;align-items:center;justify-content:center;gap:7px;height:{h}px;padding:0 {px}px;"
        f"border-radius:{h // 2}px;font-size:{fs}px;font-weight:{fw};white-space:nowrap;flex-shrink:0;{look}"
        + (";flex-grow:1" if grow else "")
    )
    if fit:
        style = style.replace("flex-shrink:0", "flex:1 1 0;min-width:0").replace(f"padding:0 {px}px", "padding:0 8px")
    inner = (icon(ico, 15 if size != "l" else 16) if ico else "") + (f"<span>{label}</span>" if label else "") + (icon(trail, 14) if trail else "")
    al = f' aria-label="{aria}"' if aria else ""
    if href:
        return f'<a class="btn" href="{href}"{al} style="{style}">{inner}</a>'
    return f'<button class="btn" type="button"{al} style="{style}">{inner}</button>'


def iconbtn(ico, aria, size=30, href=None):
    style = (
        f"display:inline-flex;align-items:center;justify-content:center;width:{size}px;height:{size}px;"
        f"border-radius:{size // 2}px;background:{T['glass']};border:1px solid {T['glassLine']};color:{T['ink2']};flex-shrink:0"
    )
    if href:
        return f'<a class="btn" href="{href}" aria-label="{aria}" style="{style}">{icon(ico, 16)}</a>'
    return f'<button class="btn" type="button" aria-label="{aria}" style="{style}">{icon(ico, 16)}</button>'


def pill(text, tone="neutral", ico=None):
    fg, bg = {
        "neutral": (T["ink2"], T["glass"]),
        "accent": (T["accentText"], T["accentSoft"]),
        "amber": (T["amber"], T["amberSoft"]),
        "red": (T["red"], T["redSoft"]),
    }[tone]
    return (
        f'<span style="display:inline-flex;align-items:center;gap:5px;height:20px;padding:0 8px;border-radius:10px;'
        f'font-size:11.5px;font-weight:500;white-space:nowrap;color:{fg};background:{bg}">'
        + (icon(ico, 12, sw=1.9) if ico else "")
        + f"{text}</span>"
    )


def eyebrow(text, color=None):
    return f'<div style="font-size:11px;font-weight:600;letter-spacing:0.06em;text-transform:uppercase;color:{color or T["ink3"]}">{text}</div>'


def mono(text, color=None, size=11.5):
    return f'<span style="font-family:{MONO};font-size:{size}px;color:{color or T["ink3"]}">{text}</span>'


def icontile(name, size=30, tone="neutral"):
    fg, bg = {
        "neutral": (T["ink2"], T["glass"]),
        "accent": (T["accentText"], T["accentSoft"]),
        "amber": (T["amber"], T["amberSoft"]),
        "red": (T["red"], T["redSoft"]),
    }[tone]
    return (
        f'<span aria-hidden="true" style="display:inline-flex;align-items:center;justify-content:center;width:{size}px;height:{size}px;'
        f'border-radius:{round(size * 0.28)}px;background:{bg};color:{fg};flex-shrink:0">{icon(name, round(size * 0.6))}</span>'
    )


def appicon(letters, size=28, tone=0):
    """Neutral stand-in for a third-party app icon."""
    fills = [T["keep"], T["keep2"], T["keep3"], T["keep4"]]
    return (
        f'<span aria-hidden="true" style="display:inline-flex;align-items:center;justify-content:center;width:{size}px;height:{size}px;'
        f'border-radius:{round(size * 0.24)}px;background:{fills[tone % 4]};color:{T["ink"]};font-size:{round(size * 0.4)}px;font-weight:600;flex-shrink:0">{letters}</span>'
    )


def panel(inner, pad="0", extra=""):
    return f'<section style="background:{T["panel"]};border:1px solid {T["line"]};border-radius:14px;padding:{pad};{extra}">{inner}</section>'


def gb(v):
    return f"{v:,.1f}"


# ---------------------------------------------------------------- tile map (1 tile = 1 GB)
def tilemap(uid, segments, rows=17, pitch=16.5, tile=13, total=None, label="Disk map", extra_defs="", overlay="", rx=3.2, sw=1.4):
    """segments: list of (count, kind). kind in keep, keep2, review, safe, free, freed, dim, found."""
    total = total or sum(c for c, _ in segments)
    cols = -(-total // rows)
    wpx = cols * pitch - (pitch - tile)
    hpx = rows * pitch - (pitch - tile)

    def pat(kind):
        pid = f"{uid}-{kind}"
        if kind == "review":
            body = f'<rect x="{sw / 2}" y="{sw / 2}" width="{tile - sw}" height="{tile - sw}" rx="{max(rx - sw / 2, 0.4):g}" fill="{T["accentSoft"]}" stroke="{T["mark"]}" stroke-width="{sw}"/>'
        elif kind == "freed":
            body = f'<rect x="0.6" y="0.6" width="{tile - 1.2}" height="{tile - 1.2}" rx="{rx - 0.5}" fill="none" stroke="{T["accentLine"]}" stroke-width="1.2" stroke-dasharray="2.2 2.2"/>'
        else:
            fill = {
                "keep": T["keep"], "keep2": T["keep2"], "keep3": T["keep3"], "keep4": T["keep4"],
                "safe": T["mark"], "found": T["mark"], "free": T["free"], "dim": T["keep4"],
            }[kind]
            body = f'<rect width="{tile}" height="{tile}" rx="{rx}" fill="{fill}"/>'
        return f'<pattern id="{pid}" width="{pitch}" height="{pitch}" patternUnits="userSpaceOnUse">{body}</pattern>'

    kinds = []
    for _, k in segments:
        if k not in kinds:
            kinds.append(k)
    defs = "".join(pat(k) for k in kinds) + extra_defs

    shapes = []
    start = 0
    for count, kind in segments:
        a, b = start, start + count
        start = b
        ca, ra = divmod(a, rows)  # column-major: column index, row within column
        cb, rb = divmod(b, rows)
        fill = f'url(#{uid}-{kind})'

        def rect(c, r, ncols, nrows):
            return f'<rect x="{c * pitch:g}" y="{r * pitch:g}" width="{ncols * pitch:g}" height="{nrows * pitch:g}" fill="{fill}"/>'

        if ca == cb:
            if rb > ra:
                shapes.append(rect(ca, ra, 1, rb - ra))
        else:
            if ra > 0:
                shapes.append(rect(ca, ra, 1, rows - ra))
                ca += 1
            if cb > ca:
                shapes.append(rect(ca, 0, cb - ca, rows))
            if rb > 0:
                shapes.append(rect(cb, 0, 1, rb))
    return (
        f'<svg role="img" aria-label="{label}" width="{wpx:g}" height="{hpx:g}" viewBox="0 0 {wpx:g} {hpx:g}" style="display:block;flex-shrink:0">'
        f"<defs>{defs}</defs>{''.join(shapes)}{overlay}</svg>"
    )


def swatch(kind, size=11):
    r = 3
    if kind == "review":
        s = f"background:{T['accentSoft']};border:1.4px solid {T['mark']}"
    elif kind == "freed":
        s = f"border:1.2px dashed {T['accentLine']}"
    else:
        s = f"background:{ {'keep': T['keep'], 'keep2': T['keep2'], 'keep3': T['keep3'], 'keep4': T['keep4'], 'safe': T['mark'], 'free': T['free']}[kind] }"
    return f'<span aria-hidden="true" style="display:inline-block;width:{size}px;height:{size}px;border-radius:{r}px;box-sizing:border-box;{s};flex-shrink:0"></span>'


def legend(items, note="1 tile = 1 GB"):
    cells = "".join(
        f'<div style="display:flex;align-items:center;gap:7px">{swatch(k)}<span style="color:{T["ink2"]}">{name}</span>'
        f'<span style="color:{T["ink3"]};font-variant-numeric:tabular-nums">{val}</span></div>'
        for k, name, val in items
    )
    return (
        f'<div style="display:flex;align-items:center;gap:22px;font-size:12px;height:20px">{cells}'
        f'<div style="flex-grow:1"></div><span style="color:{T["ink3"]}">{note}</span></div>'
    )


# ---------------------------------------------------------------- window shell
NAV = [
    (None, [("overview", "Overview", "Main.dc.html", "tiles", None)]),
    ("Clean", [
        ("junk", "System Junk", "SystemJunk.dc.html", "sparkle", "18.6 GB"),
        ("dev", "Developer", "Developer.dc.html", "code", "267.8 GB"),
        ("large", "Large &amp; Old Files", "LargeFiles.dc.html", "archive", "22.4 GB"),
        ("dupes", "Duplicates", "Duplicates.dc.html", "copies", None),
    ]),
    ("Manage", [
        ("apps", "Applications", "Applications.dc.html", "window", "6 updates"),
        ("startup", "Startup Items", "Startup.dc.html", "power", "2 new"),
        ("maint", "Maintenance", "Maintenance.dc.html", "sliders", None),
    ]),
    ("Inspect", [
        ("map", "Disk Map", "DiskMap.dc.html", "treemap", None),
        ("protect", "Protection", "Protection.dc.html", "shield", None),
    ]),
]


def traffic():
    dots = "".join(
        f'<span style="width:12px;height:12px;border-radius:6px;background:{c}"></span>' for c in ("#FF5F57", "#FEBC2E", "#28C840")
    )
    return f'<div aria-hidden="true" style="display:flex;align-items:center;gap:8px;height:46px;padding-left:8px;flex-shrink:0">{dots}</div>'


def diskmeter(state="found"):
    """Sidebar footer: the startup disk in one line."""
    if state == "found":
        segs = [(49.4, T["keep2"]), (12.6, T["accentLine"]), (18.4, T["mark"])]
        free = "194.8 GB free of 994.7 GB"
    elif state == "clean":
        segs = [(49.4, T["keep2"]), (12.6, T["accentLine"])]
        free = "378.1 GB free of 994.7 GB"
    else:
        segs = [(80.4, T["keep2"])]
        free = "194.8 GB free of 994.7 GB"
    bar = "".join(f'<span style="width:{w}%;background:{c}"></span>' for w, c in segs)
    return (
        f'<div style="padding:12px 10px 4px;border-top:1px solid {T["line"]};display:flex;flex-direction:column;gap:8px">'
        f'<div style="display:flex;align-items:center;gap:8px;color:{T["ink2"]};font-size:12.5px;font-weight:500">{icon("drive", 16)}<span style="flex-grow:1">Macintosh HD</span>'
        f'<a class="btn" href="Settings.dc.html" aria-label="Settings" style="display:inline-flex;color:{T["ink3"]}">{icon("gear", 16)}</a></div>'
        f'<div aria-hidden="true" style="display:flex;gap:2px;height:5px;border-radius:3px;overflow:hidden;background:{T["free"]}">{bar}</div>'
        f'<div style="font-size:11.5px;color:{T["ink3"]};font-variant-numeric:tabular-nums">{free}</div>'
        f"</div>"
    )


def update_slot(kind):
    """Sidebar slot above the disk meter: the one-time question, or a release that is waiting."""
    if kind == "available":
        return (
            f'<a class="nav" href="Updates.dc.html" style="display:flex;align-items:center;gap:9px;height:32px;padding:0 10px;margin-bottom:8px;'
            f'border-radius:8px;font-size:12.5px;font-weight:500;white-space:nowrap;color:{T["accentText"]}">{icon("download", 16)}<span>Sauber 1.5.0 is available</span></a>'
        )
    if kind == "ask":
        def small(label):
            return (
                f'<button class="btn" type="button" style="height:24px;padding:0 13px;border-radius:12px;font-size:12px;font-weight:500;'
                f'background:{T["glass"]};border:1px solid {T["glassLine"]};color:{T["ink"]}">{label}</button>'
            )
        return (
            f'<div style="padding:0 10px 14px;display:flex;flex-direction:column;gap:8px">'
            f'<div style="font-size:12px;line-height:1.4;color:{T["ink2"]}">Check GitHub daily for new versions?</div>'
            f'<div style="display:flex;gap:6px">{small("Yes")}{small("No")}</div></div>'
        )
    return ""


def sidebar(active, badges=True, disk="found", update=None):
    out = []
    for group, items in NAV:
        if group:
            out.append(f'<div style="font-size:11px;font-weight:600;color:{T["ink3"]};padding:16px 10px 6px">{group}</div>')
        for key, label, href, ico, badge in items:
            on = key == active
            st = (
                f"display:flex;align-items:center;gap:10px;height:32px;padding:0 10px;border-radius:8px;font-weight:500;"
                f"color:{T['ink'] if on else T['ink2']}" + (f";background:{T['navActive']}" if on else "")
            )
            b = ""
            if badge and badges:
                b = f'<span style="font-size:11.5px;font-weight:400;color:{T["ink2"] if on else T["ink3"]};font-variant-numeric:tabular-nums;white-space:nowrap">{badge}</span>'
            cur = ' aria-current="page"' if on else ""
            out.append(
                f'<a class="nav" href="{href}"{cur} style="{st}">{icon(ico, 17, T["accentText"] if on else T["ink3"])}'
                f'<span style="flex-grow:1;white-space:nowrap">{label}</span>{b}</a>'
            )
    return (
        f'<nav aria-label="Sauber sections" style="width:{SIDE_W}px;margin:8px 0 8px 8px;padding:0 8px 10px;border-radius:14px;'
        f'background:{T["side"]};border:1px solid {T["sideLine"]};display:flex;flex-direction:column;flex-shrink:0">'
        f'{traffic()}<div style="display:flex;flex-direction:column;gap:2px">{"".join(out)}</div>'
        f'<div style="flex-grow:1"></div>{update_slot(update)}{diskmeter(disk)}</nav>'
    )


def topbar(title, tools="", sub=None):
    s = f'<span style="font-size:12.5px;color:{T["ink3"]}">{sub}</span>' if sub else ""
    return (
        f'<header style="height:54px;display:flex;align-items:center;gap:12px;flex-shrink:0">'
        f'<h1 style="margin:0;font-size:15px;font-weight:600;letter-spacing:-0.01em">{title}</h1>{s}'
        f'<div style="flex-grow:1"></div><div style="display:flex;align-items:center;gap:8px">{tools}</div></header>'
    )


def window(active, title, content, tools="", sub=None, badges=True, disk="found", pad="0 37px", w=W, h=H, update=None):
    return (
        f'<div style="width:{w}px;height:{h}px;box-sizing:border-box;display:flex;background:{T["bg"]};color:{T["ink"]};'
        f"font-family:{FONT};font-size:13px;line-height:1.35;-webkit-font-smoothing:antialiased;overflow:hidden;color-scheme:{T['scheme']}\">"
        f"{sidebar(active, badges, disk, update)}"
        f'<main style="flex-grow:1;min-width:0;display:flex;flex-direction:column;padding:{pad}">{topbar(title, tools, sub)}{content}</main>'
        f"</div>"
    )


def css():
    return (
        "body{margin:0}\n"
        "*{box-sizing:border-box}\n"
        "a{color:inherit;text-decoration:none}\n"
        "a:hover{color:inherit}\n"
        "button{font:inherit;color:inherit;border:0;background:none;padding:0;margin:0;cursor:pointer}\n"
        "p,h1,h2,h3{margin:0}\n"
        f".nav:hover,.row:hover{{background:{T['hover']}}}\n"
        ".btn:hover{filter:brightness(1.12)}\n"
        "table{border-collapse:separate;border-spacing:0;overflow:clip}\n"
        "th{font-weight:500;text-align:left}\n"
        f".t tbody tr:hover td,.t tbody tr:hover th{{background:{T['hover']}}}\n"
        ".t tbody tr:last-child td,.t tbody tr:last-child th{border-bottom:0}\n"
        "input::placeholder{color:inherit;opacity:1}\n"
    )


def page(title, body, w=W, h=H, extra_css=""):
    return (
        "<!doctype html>\n"
        '<html lang="en">\n<head>\n<meta charset="utf-8">\n'
        f"<title>{title}</title>\n"
        '<script src="./support.js"></script>\n</head>\n<body>\n<x-dc>\n<helmet>\n'
        '<link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&amp;display=swap" rel="stylesheet">\n'
        f"<style>\n{css()}{extra_css}</style>\n</helmet>\n"
        f"{body}\n</x-dc>\n"
        f"<script type=\"text/x-dc\" data-dc-script data-props='{{\"$preview\":{{\"width\":{w},\"height\":{h}}}}}'>\n"
        "class Component extends DCLogic {\nrenderVals() {\nreturn {};\n}\n}\n</script>\n</body>\n</html>\n"
    )


# ---------------------------------------------------------------- more atoms
def seg(items, label="View"):
    """items: (text, count, active, href)."""
    out = []
    for text, count, on, href in items:
        st = (
            f"display:inline-flex;align-items:center;gap:6px;height:26px;padding:0 12px;border-radius:13px;font-size:12.5px;"
            f"font-weight:500;white-space:nowrap;color:{T['ink'] if on else T['ink2']}" + (f";background:{T['glassOn']}" if on else "")
        )
        c = f'<span style="color:{T["ink2"] if on else T["ink3"]};font-variant-numeric:tabular-nums">{count}</span>' if count else ""
        cur = ' aria-current="true"' if on else ""
        if href:
            out.append(f'<a class="btn" href="{href}"{cur} style="{st}">{text}{c}</a>')
        else:
            out.append(f'<button class="btn" type="button"{cur} style="{st}">{text}{c}</button>')
    return (
        f'<div role="group" aria-label="{label}" style="display:inline-flex;gap:2px;padding:2px;border-radius:15px;'
        f'background:{T["glass"]};border:1px solid {T["glassLine"]};flex-shrink:0">{"".join(out)}</div>'
    )


def search(placeholder="Search", width=190):
    return (
        f'<label style="display:flex;align-items:center;gap:7px;height:30px;width:{width}px;padding:0 11px;border-radius:15px;'
        f'background:{T["glass"]};border:1px solid {T["glassLine"]};color:{T["ink3"]};flex-shrink:0">{icon("search", 15)}'
        f'<input type="search" aria-label="{placeholder}" placeholder="{placeholder}" style="flex-grow:1;min-width:0;border:0;outline:0;'
        f'background:transparent;color:{T["ink"]};font:inherit;font-size:12.5px;padding:0"></label>'
    )


def kv(pairs):
    rows = "".join(
        f'<div style="display:flex;justify-content:space-between;align-items:center;gap:12px;min-height:26px;font-size:12px">'
        f'<span style="color:{T["ink3"]};white-space:nowrap">{k}</span>'
        f'<span style="color:{T["ink"]};font-variant-numeric:tabular-nums;text-align:right">{v}</span></div>'
        for k, v in pairs
    )
    return f'<div style="display:flex;flex-direction:column">{rows}</div>'


def footer_bar(note, buttons, h=76):
    return (
        f'<footer style="display:flex;align-items:center;gap:10px;height:{h}px;flex-shrink:0">'
        f'<p style="font-size:12px;color:{T["ink3"]};flex-grow:1">{note}</p>{buttons}</footer>'
    )


def clip(text, color=None, size=None, weight=None, family=None):
    st = "white-space:nowrap;overflow:hidden;text-overflow:ellipsis"
    if color:
        st += f";color:{color}"
    if size:
        st += f";font-size:{size}px"
    if weight:
        st += f";font-weight:{weight}"
    if family:
        st += f";font-family:{family}"
    return f'<div style="{st}">{text}</div>'


def table(cols, rows, row_h=44, rowhead=None, size=12.5, head=True):
    """cols: (label, width %, align). rows: (cells, selected)."""
    ths = "".join(
        f'<th scope="col" style="width:{p}%;height:32px;padding:0 10px;font-size:11.5px;color:{T["ink3"]};text-align:{a};'
        f'border-bottom:1px solid {T["line"]};white-space:nowrap">{l or "<br>"}</th>'
        for l, p, a in cols
    )
    body = []
    for n, (cells, sel) in enumerate(rows):
        tds = []
        for i, (c, (_, p, a)) in enumerate(zip(cells, cols)):
            bg = f"background:{T['panel2']};" if sel else ""
            wd = f"width:{p}%;" if (n == 0 and not head) else ""
            st = f"{wd}{bg}height:{row_h}px;padding:0 10px;text-align:{a};border-bottom:1px solid {T['line']};vertical-align:middle"
            if i == rowhead:
                tds.append(f'<th scope="row" style="{st};font-weight:400">{c or "<br>"}</th>')
            else:
                tds.append(f'<td style="{st}">{c or "<br>"}</td>')
        body.append("<tr>" + "".join(tds) + "</tr>")
    return (
        f'<table class="t" style="width:100%;table-layout:fixed;font-size:{size}px">' + (f"<thead><tr>{ths}</tr></thead>" if head else "") +
        f'<tbody>{"".join(body)}</tbody></table>'
    )


def spinner(size=16):
    return (
        f'<svg class="spin" aria-hidden="true" width="{size}" height="{size}" viewBox="0 0 20 20" fill="none" style="flex-shrink:0;display:block">'
        f'<circle cx="10" cy="10" r="7.2" stroke="{T["line2"]}" stroke-width="2"/>'
        f'<path d="M10 2.8a7.2 7.2 0 0 1 7.2 7.2" stroke="{T["accentText"]}" stroke-width="2" stroke-linecap="round"/></svg>'
    )


def sizebar(pct, color=None, width=64):
    return (
        f'<span aria-hidden="true" style="display:inline-block;width:{width}px;height:4px;border-radius:2px;background:{T["free"]};overflow:hidden;flex-shrink:0">'
        f'<span style="display:block;width:{pct}%;height:4px;border-radius:2px;background:{color or T["keep3"]}"></span></span>'
    )


def wb(path):
    """Let long paths wrap after slashes instead of mid-word."""
    return path.replace("/", "/<wbr>")
