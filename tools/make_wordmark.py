#!/usr/bin/env python3
"""Compose the DownloadFlow wordmark (icon + name + tagline) for light/dark backgrounds.

usage: python3 tools/make_wordmark.py
Requires: Pillow, macOS system font /System/Library/Fonts/SFNS.ttf
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "Resources" / "AppIcon.png"
OUT = ROOT / "docs"
SF = "/System/Library/Fonts/SFNS.ttf"

W, H = 2120, 600
ICON_PX = 420
IX, IY = 40, 90
TX = IX + ICON_PX + 64

def tracked(draw, xy, text, font, fill, tracking=0.0):
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=font, fill=fill)
        x += font.getlength(ch) + tracking

def make(dark: bool):
    fg = (255, 255, 255, 255) if dark else (9, 14, 24, 255)
    sub = (160, 174, 196, 255) if dark else (88, 99, 117, 255)

    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    icon = Image.open(ICON).convert("RGBA").resize((ICON_PX, ICON_PX), Image.LANCZOS)
    canvas.alpha_composite(icon, (IX, IY))

    title_font = ImageFont.truetype(SF, 172)
    title_font.set_variation_by_name("Bold")
    sub_font = ImageFont.truetype(SF, 55)

    d = ImageDraw.Draw(canvas)
    # tight bounds for optical alignment
    tb = d.textbbox((0, 0), "DownloadFlow", font=title_font)
    title_top = IY + 88
    tracked(d, (TX - tb[0], title_top - tb[1]), "DownloadFlow", title_font, fg, tracking=-3.5)

    tag = "Download to upload. Without the detour."
    tracked(d, (TX + 6, title_top + (tb[3] - tb[1]) + 44), tag, sub_font, sub, tracking=0.8)

    # trim excess transparent space on the right (keep the vertical padding)
    right = canvas.getbbox()[2] + 56
    canvas = canvas.crop((0, 0, min(W, right), H))

    suffix = "dark" if dark else "light"
    out = OUT / f"logo-wordmark-{suffix}.png"
    canvas.save(out)
    print("wrote", out.relative_to(ROOT), canvas.size)

OUT.mkdir(parents=True, exist_ok=True) if not OUT.exists() else None
make(False)
make(True)
# square icon copy for README / store listings
Image.open(ICON).save(OUT / "logo.png")
print("wrote docs/logo.png")
