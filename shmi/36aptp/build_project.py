"""Build the 36APTP SHMI work tree with pre-rendered image UI assets."""
from __future__ import annotations

import hashlib
import json
import shutil
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]
DEMO = Path(r"D:\Work\shmictrl-36atp-extract\work")
WORK = ROOT / "work"
PIC_SRC = REPO / "gpu" / "MacStatus" / "pic"
TOOL_WORK = Path(r"D:\Work\shmictrl-macstatus\work")
TOOL_OUT = Path(r"D:\Work\shmictrl-macstatus\out")

RING_N = 21
RING = 68
CAP_W, CAP_H = 60, 20
DIG_W, DIG_H = 12, 18
PLATE = (8, 14, 22)
HUB = (12, 22, 34)
ASC_W, ASC_H = 10, 18
TITLE_W, TITLE_H = 52, 18
ARROW = 22
AUTO_W, AUTO_H = 56, 18

CAPS = ["CPU", "GPU", "内存", "硬盘", "网络", "交换", "电池"]
CAP_COLORS = [
    (80, 220, 255),
    (120, 230, 140),
    (255, 206, 84),
    (255, 150, 72),
    (120, 176, 255),
    (206, 150, 255),
    (130, 230, 160),
]
TITLES = ["运行", "压力", "读写", "负载", "地址", "进程"]


def attr(val):
    return {"val": val}


def button(name, x1, y1, x2, y2):
    return {
        "comname": name,
        "comclass": "button",
        "attr": {
            "x1": attr(x1),
            "y1": attr(y1),
            "x2": attr(x2),
            "y2": attr(y2),
            "text": attr(""),
            "bc": attr(63),
            "cc": attr(63),
            "dotm": attr(16),
        },
    }


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    name = "msyhbd.ttc" if bold else "msyh.ttc"
    path = Path(r"C:\Windows\Fonts") / name
    if not path.exists():
        path = Path(r"C:\Windows\Fonts\simhei.ttf")
    return ImageFont.truetype(str(path), size)


def text_size(draw: ImageDraw.ImageDraw, text: str, fnt) -> tuple[int, int]:
    box = draw.textbbox((0, 0), text, font=fnt)
    return box[2] - box[0], box[3] - box[1]


def draw_centered(im: Image.Image, text: str, fnt, fill, shadow=(8, 12, 18)) -> None:
    draw = ImageDraw.Draw(im)
    w, h = text_size(draw, text, fnt)
    x = (im.width - w) // 2
    y = (im.height - h) // 2 - 1
    draw.text((x + 1, y + 1), text, font=fnt, fill=shadow)
    draw.text((x, y), text, font=fnt, fill=fill)


def key_background(im: Image.Image) -> Image.Image:
    """Keep pure black as the transparent key; lift other near-black pixels."""
    px = im.load()
    for y in range(im.height):
        for x in range(im.width):
            r, g, b = px[x, y]
            if (r, g, b) == (0, 0, 0):
                continue
            if ((r >> 3) << 11 | (g >> 2) << 5 | (b >> 3)) == 0:
                px[x, y] = (8, 12, 16)
    return im


def render_ring(frame: int) -> Image.Image:
    scale = 6
    size = RING * scale
    im = Image.new("RGB", (size, size), (0, 0, 0))
    draw = ImageDraw.Draw(im)
    pad = 4 * scale
    box = [pad, pad, size - pad - 1, size - pad - 1]
    draw.ellipse(box, outline=(42, 68, 90), width=6 * scale)
    pct = frame / (RING_N - 1)
    if pct > 0:
        # Pillow arc: 0 deg is 3 o'clock, increasing clockwise. Start at 12 o'clock.
        draw.arc(box, start=-90, end=-90 + pct * 360.0, fill=(72, 220, 236), width=6 * scale)
    hub = 25 * scale
    draw.ellipse(
        [size // 2 - hub, size // 2 - hub, size // 2 + hub + 1, size // 2 + hub + 1],
        fill=HUB,
    )
    im = im.resize((RING, RING), Image.Resampling.LANCZOS)
    px = im.load()
    cx = cy = (RING - 1) / 2.0
    outer = RING / 2.0 - 0.6
    inner = 24.2
    for y in range(RING):
        for x in range(RING):
            dx = x - cx
            dy = y - cy
            r = (dx * dx + dy * dy) ** 0.5
            pr, pg, pb = px[x, y]
            if r < inner:
                px[x, y] = HUB
                continue
            if r > outer + 0.9:
                px[x, y] = (0, 0, 0)
                continue
            # Soft outer falloff keeps the keyed ring from stair-stepping.
            if r > outer:
                fade = max(0.0, 1.0 - (r - outer) / 0.9)
                pr = int(pr * fade)
                pg = int(pg * fade)
                pb = int(pb * fade)
            if pr + pg + pb < 22:
                px[x, y] = (0, 0, 0)
            else:
                px[x, y] = (pr, pg, pb)
    return key_background(im)


def strip(frames: list[Image.Image]) -> Image.Image:
    w = sum(im.width for im in frames)
    h = max(im.height for im in frames)
    out = Image.new("RGB", (w, h), (0, 0, 0))
    x = 0
    for im in frames:
        out.paste(im, (x, 0))
        x += im.width
    return out


def glyph_cell(text: str, w: int, h: int, fnt, fill, bg=(0, 0, 0)) -> Image.Image:
    im = Image.new("RGB", (w, h), bg)
    draw_centered(im, text, fnt, fill)
    if bg == (0, 0, 0):
        return key_background(im)
    return im


def plate(w: int, h: int, fill, edge) -> Image.Image:
    im = Image.new("RGB", (w, h), fill)
    draw = ImageDraw.Draw(im)
    draw.line([(0, h - 1), (w - 1, h - 1)], fill=edge)
    return im


def render_assets(pic_dir: Path) -> dict:
    rings = strip([render_ring(i) for i in range(RING_N)])
    rings.save(pic_dir / "7.bmp")

    cap_font = font(15, bold=True)
    caps = []
    for text, color in zip(CAPS, CAP_COLORS):
        caps.append(glyph_cell(text, CAP_W, CAP_H, cap_font, color))
    strip(caps).save(pic_dir / "8.bmp")

    dig_font = ImageFont.truetype(r"C:\Windows\Fonts\consolab.ttf", 15)
    digits = [glyph_cell(ch, DIG_W, DIG_H, dig_font, (245, 248, 252), HUB) for ch in "0123456789%"]
    digits.append(glyph_cell("无", DIG_W, DIG_H, font(10, bold=True), (245, 248, 252), HUB))
    strip(digits).save(pic_dir / "9.bmp")

    asc_font = ImageFont.truetype(r"C:\Windows\Fonts\consolab.ttf", 14)
    glyphs = []
    for code in range(32, 127):
        ch = chr(code)
        im = Image.new("RGB", (ASC_W, ASC_H), PLATE)
        if ch != " ":
            draw = ImageDraw.Draw(im)
            box = draw.textbbox((0, 0), ch, font=asc_font)
            tw, th = box[2] - box[0], box[3] - box[1]
            tx = max(0, (ASC_W - tw) // 2 - box[0])
            ty = max(0, (ASC_H - th) // 2 - box[1])
            draw.text((tx, ty), ch, font=asc_font, fill=(236, 242, 248))
        glyphs.append(im)
    strip(glyphs).save(pic_dir / "10.bmp")

    title_font = font(14, bold=True)
    titles = [glyph_cell(text, TITLE_W, TITLE_H, title_font, (168, 214, 230), PLATE) for text in TITLES]
    strip(titles).save(pic_dir / "11.bmp")

    hdmi = glyph_cell("HDMI", 52, 18, font(14, bold=True), (180, 230, 255), PLATE)
    hdmi.save(pic_dir / "12.bmp")

    dock = plate(400, 78, PLATE, (48, 92, 120))
    dock.save(pic_dir / "13.bmp")

    top = plate(400, 28, PLATE, (48, 92, 120))
    top.save(pic_dir / "14.bmp")

    arrows = []
    scale = 4
    for direction in (-1, 1):
        big = Image.new("RGB", (ARROW * scale, ARROW * scale), PLATE)
        draw = ImageDraw.Draw(big)
        if direction < 0:
            pts = [(14 * scale, 4 * scale), (6 * scale, 11 * scale), (14 * scale, 18 * scale)]
        else:
            pts = [(8 * scale, 4 * scale), (16 * scale, 11 * scale), (8 * scale, 18 * scale)]
        draw.line(pts, fill=(220, 236, 246), width=2 * scale, joint="curve")
        arrows.append(big.resize((ARROW, ARROW), Image.Resampling.LANCZOS))
    strip(arrows).save(pic_dir / "15.bmp")

    auto_font = font(12, bold=True)
    autos = [
        glyph_cell("手动", AUTO_W, AUTO_H, auto_font, (210, 220, 230), PLATE),
        glyph_cell("自动", AUTO_W, AUTO_H, auto_font, (120, 230, 170), PLATE),
    ]
    strip(autos).save(pic_dir / "16.bmp")

    press_font = font(14, bold=True)
    presses = [
        glyph_cell("正常", 44, 18, press_font, (120, 230, 170), PLATE),
        glyph_cell("警告", 44, 18, press_font, (255, 206, 84), PLATE),
        glyph_cell("临界", 44, 18, press_font, (255, 120, 96), PLATE),
    ]
    strip(presses).save(pic_dir / "17.bmp")

    meta = {}
    for n, keyed in (
        (7, True),
        (8, True),
        (9, False),
        (10, False),
        (11, False),
        (12, False),
        (13, False),
        (14, False),
        (15, False),
        (16, False),
        (17, False),
    ):
        im = Image.open(pic_dir / f"{n}.bmp")
        meta[str(n)] = {
            "filename": f"{n}.bmp",
            "mode": 0,
            "w": im.width,
            "h": im.height,
            "tc": 0 if keyed else 65535,
            "t": 128 if keyed else 0,
        }
    return meta


def hash_string(s: str) -> int:
    h = 0
    for b in s.encode("gbk"):
        h = ((h << 5) ^ (h >> 27) ^ b) & 0xFFFFFFFF
    return h


def rgb565(r: int, g: int, b: int) -> int:
    return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)


def pack_image(im: Image.Image, tc: int, t: int) -> bytes:
    im = im.convert("RGB")
    out = bytearray()
    keyed = (t & 128) != 0
    for y in range(im.height):
        for x in range(im.width):
            r, g, b = im.getpixel((x, y))
            c = rgb565(r, g, b)
            if t == 0 and c == 65535:
                c = 0xF7DE
            elif keyed:
                if tc != 65535 and c == 65535:
                    c = 0xF7DE
                if c == tc:
                    c = 0xFFFF
            out.append(c & 0xFF)
            out.append((c >> 8) & 0xFF)
    return bytes(out)


def build_picbin(pic_dir: Path, pics: dict, dest: Path) -> None:
    buf = bytearray(4096)
    addr = 4096
    pixels = bytearray()
    indexes = sorted(int(k) for k in pics)
    for n in indexes:
        info = pics[str(n)]
        path = pic_dir / info["filename"]
        im = Image.open(path).convert("RGB")
        if im.size != (info["w"], info["h"]):
            raise SystemExit(f"pic {n} size {im.size} != {(info['w'], info['h'])}")
        blob = pack_image(im, int(info["tc"]), int(info.get("t", 0)))
        h = hash_string(info["filename"])
        buf[n * 4 : n * 4 + 4] = h.to_bytes(4, "little")
        rec = 2048 + n * 8
        buf[rec : rec + 2] = info["w"].to_bytes(2, "little")
        buf[rec + 2 : rec + 4] = info["h"].to_bytes(2, "little")
        buf[rec + 4] = int(info.get("t", 0)) & 0xFF
        buf[rec + 5 : rec + 8] = addr.to_bytes(4, "little")[:3]
        pixels.extend(blob)
        addr += len(blob)
    end = indexes[-1] + 1
    rec = 2048 + end * 8
    buf[rec + 5 : rec + 8] = addr.to_bytes(4, "little")[:3]
    dest.write_bytes(bytes(buf) + bytes(pixels))
    print("pic.bin", dest, dest.stat().st_size, "pics", indexes[-1])


def page_script_gbk() -> bytes:
    raw = (ROOT / "page0.sc").read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raw = raw[3:]
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        text = raw.decode("gbk")
    return text.replace("\r\n", "\n").replace("\n", "\r\n").encode("gbk")


def main() -> None:
    if WORK.exists():
        shutil.rmtree(WORK)
    shutil.copytree(DEMO / "com", WORK / "com")
    shutil.copy2(DEMO / "com.bin", WORK / "com.bin")
    (WORK / "app1").mkdir(parents=True)
    (WORK / "pic").mkdir(parents=True)

    pic = {}
    for i in range(1, 7):
        src = PIC_SRC / f"{i}.jpg"
        im = Image.open(src).convert("RGB")
        im = im.resize((400, 240), Image.Resampling.LANCZOS)
        dst = WORK / "pic" / f"{i}.jpg"
        im.save(dst, "JPEG", quality=55, optimize=True)
        pic[str(i)] = {
            "filename": f"{i}.jpg",
            "mode": 0,
            "w": 400,
            "h": 240,
            "tc": 65535,
            "t": 0,
        }
    pic.update(render_assets(WORK / "pic"))

    demo = json.loads((DEMO / "project.ini").read_text(encoding="utf-8"))
    page_com = {
        "app": {
            "comname": "app",
            "comclass": "appbase",
            "attr": {
                "x1": attr(0),
                "y1": attr(0),
                "x2": attr(399),
                "y2": attr(239),
            },
        },
        "page": {
            "comname": "page",
            "comclass": "page",
            "attr": {
                "pagename": attr("状态页"),
                "x1": attr(0),
                "y1": attr(0),
                "x2": attr(399),
                "y2": attr(239),
                "mode": attr(1),
                "pn": attr(6),
                "bc": attr(0),
            },
        },
    }
    centers = [52, 126, 200, 274, 348]
    for i, cx in enumerate(centers, start=1):
        page_com[f"b{i}"] = button(f"b{i}", cx - 36, 40, cx + 36, 132)
    page_com["bwL"] = button("bwL", 0, 0, 199, 35)
    page_com["bwR"] = button("bwR", 200, 0, 399, 35)
    page_com["ba"] = button("ba", 6, 156, 199, 235)
    page_com["bn"] = button("bn", 200, 156, 393, 235)

    demo["pic"] = pic
    demo["app"]["page"] = {
        "0": {
            "name": "状态页",
            "comn": 0,
            "com": page_com,
        }
    }
    demo["ini"]["model"] = "sHMIctrl36APTP"
    demo["ini"]["ispicmake"] = 0
    demo["ini"]["basedir"] = r"D:\Work\shmictrl-macstatus\bin"
    if "6" in demo.get("font", {}):
        demo["font"] = {"6": demo["font"]["6"]}
    (WORK / "project.ini").write_text(
        json.dumps(demo, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    script = page_script_gbk()
    (ROOT / "page0.sc").write_bytes(script)
    (WORK / "app1" / "page0.sc").write_bytes(script)
    build_picbin(WORK / "pic", pic, WORK / "pic.bin")
    preview = WORK / "preview"
    preview.mkdir(exist_ok=True)
    for name in ("7.bmp", "8.bmp", "9.bmp", "10.bmp", "13.bmp", "14.bmp"):
        Image.open(WORK / "pic" / name).save(preview / (name.replace(".bmp", ".png")))
    print("work ready", WORK)
    print("script md5", hashlib.md5(script).hexdigest())


if __name__ == "__main__":
    main()
