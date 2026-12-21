#!/usr/bin/env python3
"""Generate the app icon with Pillow (no external assets needed)."""
from PIL import Image, ImageDraw, ImageFilter

S = 2048
im = Image.new("RGBA", (S, S), (0, 0, 0, 0))

def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))

# Diagonal gradient from blue to teal.
grad = Image.new("RGB", (S, S), (0, 0, 0))
px = grad.load()
c1, c2 = (36, 99, 235), (13, 172, 165)
for y in range(S):
    for x in range(0, S, 4):
        t = (x + y) / (2 * (S - 1))
        c = lerp(c1, c2, t)
        for dx in range(4):
            if x + dx < S:
                px[x + dx, y] = c

mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle((100, 100, S - 100, S - 100), radius=430, fill=255)
im.paste(grad, (0, 0), mask)
d = ImageDraw.Draw(im, "RGBA")

white = (255, 255, 255, 245)
translucent = (255, 255, 255, 210)
dark = (10, 27, 68, 255)

# Phone silhouette (left).
d.rounded_rectangle((420, 420, 905, 1580), radius=95, fill=white)
d.rounded_rectangle((462, 522, 863, 1500), radius=60, fill=dark)
d.rounded_rectangle((560, 470, 765, 500), radius=15, fill=(10, 27, 68, 255))
d.ellipse((646, 1530, 680, 1564), fill=dark)
# Few photo-like tiles inside the phone screen.
d.rounded_rectangle((505, 570, 820, 875), radius=32, fill=(61, 145, 255, 255))
d.ellipse((545, 625, 625, 705), fill=(255, 232, 163, 255))
d.polygon([(505, 850), (640, 700), (760, 790), (820, 745), (820, 875), (505, 875)], fill=(70, 208, 183, 255))
d.rounded_rectangle((505, 912, 650, 1000), radius=20, fill=(93, 171, 255, 255))
d.rounded_rectangle((678, 912, 820, 1000), radius=20, fill=(70, 208, 183, 255))

# Laptop silhouette (right).
d.rounded_rectangle((1080, 620, 1680, 1190), radius=56, fill=white)
d.rounded_rectangle((1120, 660, 1640, 1150), radius=30, fill=dark)
d.rounded_rectangle((990, 1160, 1770, 1270), radius=44, fill=white)
d.rounded_rectangle((1320, 1160, 1440, 1195), radius=20, fill=dark)
# Folder glyph on the laptop screen.
d.rounded_rectangle((1210, 760, 1390, 808), radius=18, fill=(255, 232, 163, 255))
d.rounded_rectangle((1200, 800, 1560, 1030), radius=26, fill=(255, 232, 163, 255))

# Double transfer arrows between the devices.
# Top arrow (phone -> laptop).
d.rounded_rectangle((930, 780, 1240, 838), radius=28, fill=white)
d.polygon([(1210, 710), (1370, 809), (1210, 908)], fill=white)
# Bottom arrow (laptop -> phone).
d.rounded_rectangle((780, 965, 1090, 1023), radius=28, fill=white)
d.polygon([(810, 895), (650, 994), (810, 1093)], fill=white)

# Slight inner border highlight.
border = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(border).rounded_rectangle((100, 100, S - 100, S - 100), radius=430, outline=(255, 255, 255, 55), width=12)
im = Image.alpha_composite(im, border)

im = im.resize((1024, 1024), Image.LANCZOS)
im.save("Resources/AppIcon-1024.png")

sizes = [(16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"),
         (128, "128x128"), (256, "128x128@2x"), (256, "256x256"),
         (512, "256x256@2x"), (512, "512x512"), (1024, "512x512@2x")]
import os
os.makedirs("build/AppIcon.iconset", exist_ok=True)
for px, name in sizes:
    im.resize((px, px), Image.LANCZOS).save(f"build/AppIcon.iconset/icon_{name}.png")
print("icon written")
