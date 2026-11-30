#!/usr/bin/env python3
"""400x240 panel proof, supersampled so the file matches the screen pixels.

The serial panel cannot composite the Mac desktop. This renders a glass-like
still from the current wallpaper, then Lanczos-downsamples to 400x240.
"""

import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = Path(__file__).resolve().parent
W, H = 400, 240
SCALE = 4
SW, SH = W * SCALE, H * SCALE

WALL = OUT / "_desktop.png"


def font(px):
    return ImageFont.truetype("/System/Library/Fonts/Hiragino Sans GB.ttc", px * SCALE, index=0)


def ensure_wall():
    if WALL.exists():
        return
    src = "/System/Library/CoreServices/DefaultDesktop.heic"
    subprocess.check_call(["sips", "-s", "format", "png", src, "--out", str(WALL)], stdout=subprocess.DEVNULL)


def cover(im, size):
    sw, sh = im.size
    scale = max(size[0] / sw, size[1] / sh)
    nw, nh = int(sw * scale), int(sh * scale)
    im = im.resize((nw, nh), Image.Resampling.LANCZOS)
    left = (nw - size[0]) // 2
    top = (nh - size[1]) // 2
    return im.crop((left, top, left + size[0], top + size[1]))


def glass(base, box, radius, tint=(255, 255, 255), alpha=46):
    x0, y0, x1, y1 = [int(v * SCALE) for v in box]
    crop = base.crop((x0, y0, x1, y1)).filter(ImageFilter.GaussianBlur(radius=10 * SCALE))
    veil = Image.new("RGBA", crop.size, tint + (alpha,))
    crop = Image.alpha_composite(crop.convert("RGBA"), veil)
    mask = Image.new("L", crop.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, crop.size[0] - 1, crop.size[1] - 1), radius * SCALE, fill=255)
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    layer.paste(crop, (x0, y0), mask)
    edge = Image.new("RGBA", base.size, (0, 0, 0, 0))
    pen = ImageDraw.Draw(edge)
    pen.rounded_rectangle((x0, y0, x1, y1), radius * SCALE, outline=(255, 255, 255, 90), width=max(1, SCALE // 2))
    if radius > 0:
        pen.arc((x0 + 2 * SCALE, y0 + 2 * SCALE, x1 - 2 * SCALE, y0 + radius * 3 * SCALE), 200, 340, fill=(255, 255, 255, 70), width=SCALE)
    return Image.alpha_composite(Image.alpha_composite(base, layer), edge)


def ring(base, cx, cy, radius, pct, accent):
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    cx, cy, radius = cx * SCALE, cy * SCALE, radius * SCALE
    width = 7 * SCALE
    box = (cx - radius, cy - radius, cx + radius, cy + radius)
    draw.arc(box, 0, 360, fill=(255, 255, 255, 55), width=width)
    extent = 360 * pct / 100
    if extent > 1:
        draw.arc(box, -90 - extent, -90, fill=accent + (255,), width=width)
    inner = radius - 11 * SCALE
    hole = Image.new("L", base.size, 0)
    ImageDraw.Draw(hole).ellipse((cx - inner, cy - inner, cx + inner, cy + inner), fill=255)
    blurred = base.filter(ImageFilter.GaussianBlur(radius=6 * SCALE))
    disc = Image.composite(blurred, Image.new("RGBA", base.size, (255, 255, 255, 0)), hole)
    tint = Image.new("RGBA", base.size, (255, 255, 255, 28))
    disc = Image.composite(Image.alpha_composite(disc, tint), Image.new("RGBA", base.size, (0, 0, 0, 0)), hole)
    return Image.alpha_composite(Image.alpha_composite(base, layer), disc)


def render():
    ensure_wall()
    wall = cover(Image.open(WALL).convert("RGB"), (SW, SH)).convert("RGBA")
    wall = Image.blend(wall, Image.new("RGBA", wall.size, (10, 16, 24, 255)), 0.28)
    scene = wall.filter(ImageFilter.GaussianBlur(radius=1.2 * SCALE))

    scene = glass(scene, (0, 0, W, 36), 0, (20, 24, 32), 70)
    f16 = font(15)
    f12 = font(11)
    draw = ImageDraw.Draw(scene)
    draw.text((8 * SCALE, 9 * SCALE), "MarsdeMac-mini", font=f16, fill=(255, 214, 170, 255))
    host_w = draw.textlength("MarsdeMac-mini", font=f16)
    hdmi = "HDMI 已接"
    hdmi_w = draw.textlength(hdmi, font=f16)
    draw.text(((W - 8) * SCALE - hdmi_w, 9 * SCALE), hdmi, font=f16, fill=(150, 255, 196, 255))
    tx = 8 * SCALE + host_w + 12 * SCALE
    tw = (W - 8) * SCALE - hdmi_w - tx - 10 * SCALE
    if tw > 8 * SCALE:
        clip = Image.new("RGBA", (int(tw), 16 * SCALE), (0, 0, 0, 0))
        ImageDraw.Draw(clip).text((0, 2 * SCALE), "Apple M4    ·    10核    ·    16 GB", font=f12, fill=(186, 214, 255, 230))
        scene.alpha_composite(clip, (int(tx), 11 * SCALE))

    gauges = [("CPU", 18, (0, 210, 230)), ("内存", 82, (255, 168, 72)), ("磁盘", 35, (88, 220, 140))]
    radius = 34
    cy = 48 + radius
    slot = W // 3
    for i, (title, pct, accent) in enumerate(gauges):
        cx = slot * i + slot // 2
        scene = ring(scene, cx, cy, radius, pct, accent)
        draw = ImageDraw.Draw(scene)
        draw.text((cx * SCALE, (cy - 1) * SCALE), f"{pct}%", font=f12, fill=(255, 255, 255, 240), anchor="mm")
        draw.text((cx * SCALE, (cy + radius + 12) * SCALE), title, font=f12, fill=(230, 236, 255, 230), anchor="ma")

    y0 = cy + radius + 26
    scene = glass(scene, (6, y0 - 4, W - 6, H - 6), 10, (255, 255, 255), 36)
    rows = [
        ("内存", "5.8/16 GB", (255, 140, 170), (255, 214, 120)),
        ("网络", "↓0.2 ↑0.1", (120, 210, 255), (255, 176, 96)),
        ("键盘", "100%", (190, 150, 255), (140, 235, 170)),
        ("鼠标", "95%", (255, 186, 130), (170, 205, 255)),
        ("负载", "4.1  3.2  2.8", (255, 150, 210), (170, 255, 205)),
        ("运行", "19天 23:16", (140, 190, 255), (255, 230, 150)),
    ]
    draw = ImageDraw.Draw(scene)
    for i, (label, value, lc, vc) in enumerate(rows):
        col, line = i % 2, i // 2
        x = (14 if col == 0 else 206) * SCALE
        y = (y0 + line * 16) * SCALE
        draw.text((x, y), label, font=f12, fill=lc + (255,))
        lw = draw.textlength(label, font=f12)
        draw.text((x + lw + 8 * SCALE, y), value, font=f12, fill=vc + (255,))

    native = scene.resize((W, H), Image.Resampling.LANCZOS).convert("RGB")
    native.save(OUT / "panel-400.png", quality=95)
    native.resize((W * 3, H * 3), Image.Resampling.NEAREST).save(OUT / "panel-400-pixels@3x.png")
    scene.resize((W * 2, H * 2), Image.Resampling.LANCZOS).convert("RGB").save(OUT / "design-view@2x.png", quality=95)
    print("panel-400.png", native.size)


if __name__ == "__main__":
    render()
