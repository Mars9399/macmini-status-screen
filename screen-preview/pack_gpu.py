#!/usr/bin/env python3
"""Build 400x240 wallpaper UI JPEGs and a GpuMaker project zip (.gpu)."""

import subprocess
import zipfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "gpu"
PIC = OUT / "MacStatus" / "pic"
SRC = OUT / "MacStatus" / "src"
PREVIEW = ROOT / "screen-preview" / "walls"
W, H = 400, 240
SCALE = 4

WALLS = [
    (1, "索诺玛地平线", "/System/Library/Desktop Pictures/.wallpapers/Sonoma Horizon/Sonoma Horizon.heic"),
    (2, "索诺玛", "/System/Library/Desktop Pictures/Sonoma.heic"),
    (3, "蓝色", "/System/Library/Desktop Pictures/Mac Blue.heic"),
    (4, "紫色", "/System/Library/Desktop Pictures/Mac Purple.heic"),
    (5, "橙色", "/System/Library/Desktop Pictures/iMac Orange.heic"),
    (6, "默认航拍", "/System/Library/Wallpapers/.default/DefaultAerial.heic"),
]


def font(px):
    return ImageFont.truetype("/System/Library/Fonts/Hiragino Sans GB.ttc", px * SCALE, index=0)


def to_png(src, dest):
    dest.parent.mkdir(parents=True, exist_ok=True)
    subprocess.check_call(["sips", "-s", "format", "png", src, "--out", str(dest)], stdout=subprocess.DEVNULL)


def cover(im, size):
    sw, sh = im.size
    scale = max(size[0] / sw, size[1] / sh)
    nw, nh = int(sw * scale), int(sh * scale)
    im = im.resize((nw, nh), Image.Resampling.LANCZOS)
    left, top = (nw - size[0]) // 2, (nh - size[1]) // 2
    return im.crop((left, top, left + size[0], top + size[1]))


def glass(base, box, radius, alpha):
    x0, y0, x1, y1 = [int(v * SCALE) for v in box]
    crop = base.crop((x0, y0, x1, y1)).filter(ImageFilter.GaussianBlur(8 * SCALE))
    veil = Image.new("RGBA", crop.size, (255, 255, 255, alpha))
    crop = Image.alpha_composite(crop.convert("RGBA"), veil)
    mask = Image.new("L", crop.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, crop.size[0] - 1, crop.size[1] - 1), radius * SCALE, fill=255)
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    layer.paste(crop, (x0, y0), mask)
    edge = Image.new("RGBA", base.size, (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle(
        (x0, y0, x1, y1), radius * SCALE, outline=(255, 255, 255, 80), width=max(1, SCALE // 2)
    )
    return Image.alpha_composite(Image.alpha_composite(base, layer), edge)


def ring(base, cx, cy, radius):
    layer = Image.new("RGBA", base.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    cx, cy, radius = cx * SCALE, cy * SCALE, radius * SCALE
    width = 7 * SCALE
    box = (cx - radius, cy - radius, cx + radius, cy + radius)
    draw.arc(box, 0, 360, fill=(255, 255, 255, 70), width=width)
    inner = radius - 11 * SCALE
    draw.ellipse((cx - inner, cy - inner, cx + inner, cy + inner), fill=(255, 255, 255, 36))
    return Image.alpha_composite(base, layer)


def compose(png):
    wall = cover(Image.open(png).convert("RGB"), (W * SCALE, H * SCALE)).convert("RGBA")
    scene = glass(wall, (0, 0, W, 36), 0, 78)
    scene = glass(scene, (8, 156, W - 8, H - 8), 12, 42)
    for cx in (52, 126, 200, 274, 348):
        scene = ring(scene, cx, 88, 32)
    native = scene.resize((W, H), Image.Resampling.LANCZOS).convert("RGB")
    return native


def page_text(index, name):
    body = f"{index}\r\n{name}\r\nPIC(0,0,{index});|R|A\r\n"
    return body.encode("gbk")


def main():
    PIC.mkdir(parents=True, exist_ok=True)
    SRC.mkdir(parents=True, exist_ok=True)
    PREVIEW.mkdir(parents=True, exist_ok=True)
    raw = OUT / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    for index, name, src in WALLS:
        png = raw / f"{index}.png"
        to_png(src, png)
        image = compose(png)
        jpg = PIC / f"{index}.jpg"
        image.save(jpg, format="JPEG", quality=90, subsampling=0, progressive=False)
        image.save(PREVIEW / f"{index}-{name}.png")
        (SRC / f"Page{index}.str").write_bytes(page_text(index, name))
        print(jpg, image.size)
    gpu = OUT / "MacStatus.gpu"
    if gpu.exists():
        gpu.unlink()
    with zipfile.ZipFile(gpu, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in (OUT / "MacStatus").rglob("*"):
            if path.is_file():
                archive.write(path, path.relative_to(OUT).as_posix())
    print(gpu, gpu.stat().st_size)


if __name__ == "__main__":
    main()
