# dmgbuild settings for DownloadFlow — used by scripts/package_dmg.sh
# (run with: dmgbuild -s scripts/dmg_settings.py -D root=<repo> "DownloadFlow" <out.dmg>)

import os

root = defines["root"]

files = [(os.path.join(root, "build/DownloadFlow.app"), "DownloadFlow.app")]
symlinks = {"Applications": "/Applications"}

# volume icon + window background (HiDPI variant dmg-background@2x.png is picked up automatically)
icon = os.path.join(root, "Resources/AppIcon.icns")
background = os.path.join(root, "Resources/dmg-background.png")

# window frame (title bar included); the background art is 640x420 = the content area
window_rect = ((280, 180), (640, 448))
icon_size = 128
text_size = 13
icon_locations = {
    "DownloadFlow.app": (170, 218),   # content-area (170, 190) + 28pt title bar
    "Applications": (470, 218),
}

format = "UDZO"
filesystem = "HFS+"
