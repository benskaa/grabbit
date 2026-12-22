# Settings for dmgbuild: how the disk image window looks. Used by build-dmg.sh.
# The icon places match the picture in background.html, so change both together.
import os

app = defines["app"]            # path to Grabbit.app
note = defines["note"]          # path to the "How to open" text
picture = defines["picture"]    # the two-size background picture (.tiff)

format = "ULMO"
filesystem = "HFS+"

files = [app, note]
symlinks = {"Applications": "/Applications"}
background = picture

# The window shows 660 x 440 points under a 28 point title bar. The picture is 20 points taller, so a title bar
# of another height never leaves a gap. No toolbar or side bar, so nothing hides the scene.
window_rect = ((260, 160), (660, 468))
default_view = "icon-view"
show_icon_preview = False
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 104
text_size = 12
arrange_by = None
icon_locations = {
    os.path.basename(app): (160, 200),
    "Applications": (500, 200),
    os.path.basename(note): (330, 345),
}
