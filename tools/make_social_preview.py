#!/usr/bin/env python3
"""Generate docs/social-preview.png (1280x640) for the GitHub repository."""
from PIL import Image, ImageDraw, ImageFont, ImageFilter

W, H = 1280, 640
ROOT = __file__.rsplit("/tools/", 1)[0]
FONT_ZH = "/System/Library/Fonts/STHeiti Medium.ttc"
FONT_EN = "/System/Library/Fonts/SFNS.ttf"
FONT_MONO = "/System/Library/Fonts/SFNSMono.ttf"

def font(path, size):
    try:
        return ImageFont.truetype(path, size)
    except Exception:
        return ImageFont.truetype(FONT_ZH, size)

bg = Image.new("RGB", (W, H))
px = bg.load()
c1, c2 = (8, 18, 40), (10, 87, 110)
for y in range(H):
    for x in range(W):
        t = (x / W * 0.72 + y / H * 0.28)
        px[x, y] = tuple(round(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))

# Soft glow circles.
overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
od = ImageDraw.Draw(overlay)
od.ellipse((700, -340, 1560, 520), fill=(36, 166, 255, 42))
od.ellipse((-360, 400, 480, 1000), fill=(13, 207, 179, 30))
overlay = overlay.filter(ImageFilter.GaussianBlur(90))
bg = Image.alpha_composite(bg.convert("RGBA"), overlay)
d = ImageDraw.Draw(bg)

# App icon.
icon = Image.open(f"{ROOT}/Resources/AppIcon-1024.png").convert("RGBA")
icon.thumbnail((74, 74), Image.LANCZOS)
bg.alpha_composite(icon, (64, 46))

# Small eyebrow.
def spaced(draw, xy, text, fnt, fill, tracking=2):
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=fnt, fill=fill)
        x += draw.textlength(ch, font=fnt) + tracking

spaced(d, (154, 62), "OPEN SOURCE  ·  macOS  ·  MIT", font(FONT_EN, 16), (154, 219, 247), 1)
spaced(d, (154, 88), "Android + iPhone ↔ Mac", font(FONT_EN, 15), (183, 205, 228), 1)

# Headline.
d.text((60, 138), "安卓快传", font=font(FONT_ZH, 78), fill=(255, 255, 255))
d.text((64, 246), "AndroidQuickTransfer", font=font(FONT_EN, 34), fill=(194, 238, 255))
d.rounded_rectangle((64, 302, 158, 307), radius=3, fill=(63, 215, 196))

features = [
    "Android ↔ Mac   ·   USB / ADB",
    "iPhone ↔ Mac   ·   Safari 网页快传",
    "无需手机端 App  ·  数据只在本地",
]
y = 328
for line in features:
    d.ellipse((67, y + 11, 77, y + 21), fill=(93, 226, 211))
    d.text((92, y), line, font=font(FONT_ZH, 23), fill=(236, 247, 255))
    y += 45

# Gold Star CTA pill.
cta = "在 GitHub 点个 Star"
f_cta = font(FONT_ZH, 21)
tw = d.textlength(cta, font=f_cta)
cx, cy, cw, ch = 64, 492, tw + 84, 46
d.rounded_rectangle((cx, cy, cx + cw, cy + ch), radius=23, fill=(247, 202, 74))
# five-point star drawn with polygons for reliable rendering
import math
sx, sy, sr = cx + 30, cy + ch / 2, 11
pts = []
for i in range(10):
    r = sr if i % 2 == 0 else sr * 0.44
    ang = -math.pi / 2 + i * math.pi / 5
    pts.append((sx + r * math.cos(ang), sy + r * math.sin(ang)))
d.polygon(pts, fill=(18, 30, 52))
d.text((cx + 52, cy + 10), cta, font=f_cta, fill=(16, 29, 50))

d.text((64, 586), "github.com/wangxiaoxiao521/android-quick-transfer",
       font=font(FONT_MONO, 16), fill=(168, 207, 225))

# Product screenshot on the right.
shot = Image.open(f"{ROOT}/docs/screenshot.png").convert("RGBA")
alpha_bbox = shot.getchannel("A").getbbox()
if alpha_bbox:
    shot = shot.crop(alpha_bbox)
target_w = 640
target_h = round(shot.height * target_w / shot.width)
shot = shot.resize((target_w, target_h), Image.LANCZOS)
if shot.height > H - 60:
    ratio = (H - 60) / shot.height
    shot = shot.resize((round(shot.width * ratio), H - 60), Image.LANCZOS)

# soft drop shadow
sh_mask = Image.new("L", (W, H), 0)
sd = ImageDraw.Draw(sh_mask)
sx0 = W - 360
sy0 = (H - shot.height) // 2 + 10
sd.rounded_rectangle((sx0, sy0, sx0 + shot.width, sy0 + shot.height), radius=28, fill=150)
sh_mask = sh_mask.filter(ImageFilter.GaussianBlur(26))
shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
shadow.putalpha(sh_mask)
bg = Image.alpha_composite(bg, shadow)

sx = W - shot.width - 48
sy = (H - shot.height) // 2
bg.alpha_composite(shot, (sx, sy))

# Subtle frame.
d = ImageDraw.Draw(bg)
d.rounded_rectangle((sx - 1, sy - 1, sx + shot.width + 1, sy + shot.height + 1),
                    radius=16, outline=(210, 235, 255, 70), width=1)

bg.convert("RGB").save(f"{ROOT}/docs/social-preview.png", optimize=True)
print("wrote docs/social-preview.png", bg.size)
