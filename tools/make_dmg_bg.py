#!/usr/bin/env python3
"""Draws the DMG window background (640x420 @1x and @2x). Requires Pillow + SFNS.ttf."""
from pathlib import Path
import math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SF = "/System/Library/Fonts/SFNS.ttf"
W, H = 1280, 840  # 2x

def font(size, weight):
    f = ImageFont.truetype(SF, size)
    f.set_variation_by_name(weight)
    return f

def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))

def tracked(d, xy, text, f, fill, tracking=0.0, anchor_center=None):
    if anchor_center is not None:
        total = sum(f.getlength(c) for c in text) + tracking * (len(text) - 1)
        x = anchor_center - total / 2
    else:
        x = xy[0]
    y = xy[1]
    for ch in text:
        d.text((x, y), ch, font=f, fill=fill)
        x += f.getlength(ch) + tracking

def main():
    img = Image.new("RGB", (W, H), (244, 247, 251))
    px = img.load()
    top, bot = (250, 251, 253), (235, 240, 247)
    for y in range(H):
        c = lerp(top, bot, y / (H - 1))
        for x in range(W):
            px[x, y] = c

    d = ImageDraw.Draw(img)
    # soft white glow behind the arrow / icons row
    glow = Image.new("L", (W, H), 0)
    gd = ImageDraw.Draw(glow)
    gd.ellipse((250, 190, 1030, 690), fill=150)
    glow = glow.filter(ImageFilter.GaussianBlur(90))
    img = Image.composite(Image.new("RGB", (W, H), (255, 255, 255)), img, glow)
    d = ImageDraw.Draw(img)

    # headline
    tracked(d, (0, 66), "Drag DownloadFlow into Applications", font(46, "Bold"), (15, 22, 36), tracking=-0.6, anchor_center=W / 2)
    tracked(d, (0, 136), "It’s a menu-bar app — after launching, look for the download icon in your menu bar.",
            font(25, "Regular"), (98, 110, 130), tracking=0.0, anchor_center=W / 2)

    # curved arrow between the two icons (icon centres land at x=330 / x=950, y=380 on this 2x canvas)
    arrow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ad = ImageDraw.Draw(arrow)
    pts = []
    p0, c1, c2, p3 = (516, 388), (596, 470), (688, 470), (770, 392)
    for i in range(41):
        t = i / 40
        x = (1 - t) ** 3 * p0[0] + 3 * (1 - t) ** 2 * t * c1[0] + 3 * (1 - t) * t * t * c2[0] + t ** 3 * p3[0]
        y = (1 - t) ** 3 * p0[1] + 3 * (1 - t) ** 2 * t * c1[1] + 3 * (1 - t) * t * t * c2[1] + t ** 3 * p3[1]
        pts.append((x, y))
    for i in range(len(pts) - 1):
        t = i / (len(pts) - 1)
        col = lerp((40, 130, 255), (13, 92, 235), t)
        r = 5.6 + 1.6 * math.sin(math.pi * t)
        ad.ellipse((pts[i][0] - r, pts[i][1] - r, pts[i][0] + r, pts[i][1] + r), fill=col + (255,))
    # arrow head aligned with the curve's end tangent
    ex, ey = pts[-1]
    tx, ty = p3[0] - c2[0], p3[1] - c2[1]
    tl = math.hypot(tx, ty); tx /= tl; ty /= tl
    nx, ny = -ty, tx
    tip = (ex + tx * 38, ey + ty * 38)
    bcx, bcy = ex + tx * 6, ey + ty * 6
    half = 27
    ad.polygon([tip, (bcx + nx * half, bcy + ny * half), (bcx - nx * half, bcy - ny * half)], fill=(10, 88, 232, 255))

    # shadow under the arrow
    sh = arrow.split()[3].filter(ImageFilter.GaussianBlur(8))
    shadow = Image.new("RGBA", (W, H), (20, 60, 140, 0))
    shadow.putalpha(sh.point(lambda v: int(v * 0.28)))
    img.paste(shadow, (0, 8), shadow)
    img.paste(arrow, (0, 0), arrow)
    d = ImageDraw.Draw(img)

    # footer
    tracked(d, (0, 762), "Free & open source  ·  github.com/LynneLan3/DownloadFlow", font(23, "Medium"), (132, 143, 162), tracking=0.2, anchor_center=W / 2)

    img.save(ROOT / "Resources/dmg-background@2x.png")
    img.resize((640, 420), Image.LANCZOS).save(ROOT / "Resources/dmg-background.png")
    print("wrote Resources/dmg-background.png (640x420) and @2x (1280x840)")

if __name__ == "__main__":
    main()
