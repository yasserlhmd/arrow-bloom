"""Compose store screenshots and a feature graphic from raw game shots.

Raw shots come from the game itself:
  xvfb-run godot --path game --resolution 1080x1920 -- --shots /tmp/shots
Then:
  python3 tools/store_assets.py /tmp/shots store /path/to/nunito-800.ttf
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

raw, out, font_path = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
CREAM, INK, CORAL = (245, 241, 234), (29, 27, 38), (255, 122, 61)
SHOTS = [
    ("2-picture-board", "Clear the board,\nreveal a picture"),
    ("3-hard-board", "300 levels that get\ncleverly harder"),
    ("4-levels", "15 albums to\nwork through"),
    ("5-album", "Collect every picture\nand share it"),
    ("1-home", "A fresh daily puzzle\nand friend challenges"),
]


def font(size):
    return ImageFont.truetype(font_path, size)


def rounded(im, r):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, *im.size), r, fill=255)
    im = im.convert("RGBA")
    im.putalpha(m)
    return im


def shot(name, caption, i):
    W, H = 1080, 1920
    c = Image.new("RGB", (W, H), CREAM)
    d = ImageDraw.Draw(c)
    d.rectangle((0, 0, W, 470), fill=CORAL)
    d.multiline_text((W / 2, 235), caption, font=font(76), fill="white", anchor="mm", align="center", spacing=14)
    s = Image.open(raw / f"{name}.png").convert("RGB")
    sw = 820
    s = s.resize((sw, int(s.height * sw / s.width)), Image.LANCZOS)
    s = rounded(s, 48)
    shadow = Image.new("RGBA", (sw + 80, s.height + 80), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((40, 50, sw + 40, s.height + 50), 48, fill=(0, 0, 0, 70))
    shadow = shadow.filter(ImageFilter.GaussianBlur(22))
    x, y = (W - sw) // 2, 380
    c.paste(shadow, (x - 40, y - 40), shadow)
    c.paste(s, (x, y), s)
    c.save(out / "screenshots" / f"{i + 1:02d}-{name}.png")


def feature():
    W, H = 1024, 500
    c = Image.new("RGB", (W, H), CREAM)
    d = ImageDraw.Draw(c)
    cols = [INK, CORAL, (34, 160, 107), (233, 179, 15)]
    for k, col in enumerate(cols):
        y = 145 + k * 70
        x0 = 60 + k * 34
        d.rounded_rectangle((x0, y - 10, x0 + 150, y + 10), 10, fill=col)
        d.polygon([(x0 + 146, y - 30), (x0 + 198, y), (x0 + 146, y + 30)], fill=col)
    d.text((370, 215), "Arrow Bloom", font=font(88), fill=INK, anchor="lm")
    d.text((374, 305), "Tap the arrows. Reveal the picture.", font=font(32), fill=(90, 86, 104), anchor="lm")
    c.save(out / "feature-graphic.png")


(out / "screenshots").mkdir(parents=True, exist_ok=True)
for i, (n, cap) in enumerate(SHOTS):
    shot(n, cap, i)
feature()
print("wrote", out)
