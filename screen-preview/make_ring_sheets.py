#!/usr/bin/env python3
"""Antialiased load-ring sheets, one per wallpaper.

Each sheet is picture 7–12. Columns are 9 load frames (0%…100%).
Rows are the five fixed slots: CPU, GPU, 内存, 硬盘, 网络.
Cells are cropped from that wallpaper, then the arc and percent are
painted at 4× and downsampled so the edge stays smooth on the panel.
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
PIC = ROOT / "gpu" / "MacStatus" / "pic"
CELL = 68
FRAMES = 9
SCALE = 4
SLOTS = [(52, 88), (126, 88), (200, 88), (274, 88), (348, 88)]
ACCENTS = [
    (0, 186, 214),
    (148, 108, 245),
    (232, 148, 48),
    (56, 196, 110),
    (90, 150, 255),
]


def font(size: int) -> ImageFont.ImageFont:
    for path in (
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/Library/Fonts/Arial.ttf",
    ):
        if Path(path).exists():
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def sheet_for(wall: Image.Image) -> Image.Image:
    big = wall.resize((wall.width * SCALE, wall.height * SCALE), Image.Resampling.LANCZOS)
    face = font(15 * SCALE)
    cols, rows = FRAMES, len(SLOTS)
    sheet = Image.new("RGB", (CELL * cols, CELL * rows))
    half = CELL // 2
    for row, ((cx, cy), accent) in enumerate(zip(SLOTS, ACCENTS)):
        left, top = (cx - half) * SCALE, (cy - half) * SCALE
        crop = big.crop((left, top, left + CELL * SCALE, top + CELL * SCALE)).convert("RGBA")
        for col in range(FRAMES):
            pct = col * 100 / (FRAMES - 1)
            cell = crop.copy()
            draw = ImageDraw.Draw(cell)
            radius = 32 * SCALE
            width = 6 * SCALE
            box = (
                CELL * SCALE / 2 - radius,
                CELL * SCALE / 2 - radius,
                CELL * SCALE / 2 + radius,
                CELL * SCALE / 2 + radius,
            )
            extent = 360 * pct / 100
            if extent >= 359:
                draw.arc(box, 0, 360, fill=accent, width=width)
            elif extent > 0.5:
                draw.arc(box, start=-90, end=-90 + extent, fill=accent, width=width)
            label = f"{int(round(pct))}%"
            center = CELL * SCALE / 2
            draw.text((center + SCALE, center + SCALE), label, font=face, fill=(0, 0, 0, 160), anchor="mm")
            draw.text((center, center), label, font=face, fill=(255, 255, 255, 235), anchor="mm")
            small = cell.resize((CELL, CELL), Image.Resampling.LANCZOS).convert("RGB")
            sheet.paste(small, (col * CELL, row * CELL))
    return sheet


def rgb565_be_column_major(im: Image.Image) -> bytes:
    import struct

    im = im.convert("RGB")
    pixels = im.load()
    out = bytearray()
    for x in range(im.width):
        for y in range(im.height):
            r, g, b = pixels[x, y]
            v = ((r * 31 // 255) << 11) | ((g * 63 // 255) << 5) | (b * 31 // 255)
            out += struct.pack(">H", v)
    return bytes(out)


def pack_gpu(sheets: dict[int, Image.Image]) -> None:
    import struct
    import zipfile

    src = ROOT / "dist" / "gpu-upload" / "MacStatus.gpu"
    with zipfile.ZipFile(src) as archive:
        files = {name: archive.read(name) for name in archive.namelist()}
    keys = files["temp/prj.ini.key"].decode("gbk").splitlines()
    values = files["temp/prj.ini.val"].decode("gbk").splitlines()
    settings = dict(zip(keys, values))
    settings["PPICN"] = "12"
    files["temp/prj.ini.val"] = ("\r\n".join(settings[k] for k in keys) + "\r\n").encode("gbk")

    sbin = bytearray()
    idx = bytearray(b"\xff" * 8)
    offset = 0
    images: dict[int, Image.Image] = {}
    for i in range(1, 7):
        images[i] = Image.open(PIC / f"{i}.jpg").convert("RGB")
    images.update(sheets)
    for i in range(1, 13):
        im = images[i]
        payload = rgb565_be_column_major(im)
        idx += struct.pack(">HHI", im.width, im.height, 0x100000 + offset)
        sbin += payload
        buf = io_bytes(im)
        files[f"temp/pic/{i}.jpg"] = buf
        offset += len(payload)
        print(f"flash pic {i}: {im.size} {len(payload)} bytes")
    idx += b"\xff" * (4096 - len(idx))
    files["temp/pic.idx"] = bytes(idx)
    files["temp/pic.sbin"] = bytes(sbin)
    targets = [src, ROOT / "gpu" / "MacStatus.gpu"]
    for dest in targets:
        with zipfile.ZipFile(dest, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for name, data in files.items():
                archive.writestr(name, data)
        print("wrote", dest, dest.stat().st_size)


def io_bytes(im: Image.Image) -> bytes:
    import io

    buf = io.BytesIO()
    im.convert("RGB").save(buf, format="JPEG", quality=95, subsampling=0)
    return buf.getvalue()


def main() -> None:
    out = PIC / "rings"
    out.mkdir(parents=True, exist_ok=True)
    sheets: dict[int, Image.Image] = {}
    for index in range(1, 7):
        wall = Image.open(PIC / f"{index}.jpg").convert("RGB")
        if wall.size != (400, 240):
            raise SystemExit(f"wallpaper {index} is {wall.size}")
        image = sheet_for(wall)
        path = out / f"{index + 6}.png"
        image.save(path)
        sheets[index + 6] = image
        print(path, image.size, path.stat().st_size)
    pack_gpu(sheets)


if __name__ == "__main__":
    main()
