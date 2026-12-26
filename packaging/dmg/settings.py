# The window of the Sauber disk image, for dmgbuild. dmgbuild writes the Finder window's
# state (.DS_Store) itself, so this works without a screen and without scripting Finder.
#
#   dmgbuild -s packaging/dmg/settings.py -D app=dist/Sauber.app \
#            -D background=<folder>/background.png Sauber Sauber.dmg
#
# The window and the places of the icons match packaging/dmg/DMGBackground.swift.
import os.path

app = defines["app"]  # noqa: F821 (dmgbuild provides defines)
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "APFS"
files = [app]
symlinks = {"Applications": "/Applications"}
# hide_extensions stays out: it puts Finder information on the app, and then the app's
# signature no longer passes `codesign --verify --strict`, which the updater and
# scripts/release.sh ask for. Finder does not show ".app" anyway.

# The volume has the app's own icon.
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")

# background.png and the background@2x.png beside it become one Retina picture.
background = defines["background"]  # noqa: F821
window_rect = ((200, 140), (640, 420))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
include_icon_view_settings = True

icon_size = 112
text_size = 13
arrange_by = None
icon_locations = {
    app_name: (170, 212),
    "Applications": (470, 212),
}
