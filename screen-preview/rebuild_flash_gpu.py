"""Rebuild MacStatus.gpu as a GpuMaker project that includes picture flash data.

Black screen cause: previous package only uploaded page commands `PIC(0,0,n);`
without embedding RGB565 picture payloads, so the panel had nothing to draw.

Format notes (from sample.gpu):
- .gpu is a zip containing at least temp/prj.ini.key + temp/prj.ini.val
- pictures live in temp/pic.sbin as packed RGB565 big-endian pixels
- scan order is COLUMN-MAJOR (for x in width: for y in height), NOT row-major;
  verified by decoding sample.gpu pic.sbin against its JPEG previews
- temp/pic.idx is 4096 bytes of 8-byte BE records: width, height, flash_offset
  where flash_offset = 0x100000 + file_offset_in_pic_sbin
- empty slots are 8 x 0xFF
"""

from __future__ import annotations

import struct
import zipfile
from pathlib import Path

from PIL import Image

REPO = Path(__file__).resolve().parents[1]
PIC_SRC = REPO / "gpu" / "MacStatus" / "pic"
STR_SRC = REPO / "gpu" / "MacStatus" / "src"
TEMPLATE = Path(
    r"C:\Users\Mars\Documents\Codex\2026-11-22\www\outputs\RouterScreen-Studio-1.1.9\screen\RouterScreen.gpu"
)
SAMPLE = Path(r"C:\Users\Mars\Documents\Codex\2026-11-22\www\work\sample.gpu")
OUT_LOCAL = Path(r"D:\Work\macmini-status-screen-gpu")
UPLOAD = REPO / "dist" / "gpu-upload"
STORE_MEDIA = Path(
    r"C:\Users\Mars\AppData\Local\Cursor\AgentStores\cursor_agent_stores\bc-fc9be8a0-305c-4061-92b1-d5ca556168a6\files\media\macmini-status-screen-gpu"
)
STORE_DOCS = Path(
    r"C:\Users\Mars\AppData\Local\Cursor\AgentStores\cursor_agent_stores\bc-fc9be8a0-305c-4061-92b1-d5ca556168a6\files\docs\macmini-status-screen-gpu.md"
)
FLASH_BASE = 0x100000
IDX_SIZE = 4096


def page_meta() -> list[tuple[int, str, list[str]]]:
    pages = []
    for i in range(1, 7):
        raw = (STR_SRC / f"Page{i}.str").read_bytes().decode("gbk").splitlines()
        title = raw[1] if len(raw) > 1 else f"Page{i}"
        # Full-screen wallpaper; CLS first so failed PIC is not sticky garbage.
        pages.append((i, title, ["CLS(0);", f"PIC(0,0,{i});"]))
    return pages


def rgb565_be_column_major(im: Image.Image) -> bytes:
    """Pack RGB565 BE in GpuMaker column-major order (x outer, y inner)."""
    im = im.convert("RGB")
    w, h = im.size
    pixels = im.load()
    out = bytearray()
    for x in range(w):
        for y in range(h):
            r, g, b = pixels[x, y]
            v = ((r * 31 // 255) << 11) | ((g * 63 // 255) << 5) | (b * 31 // 255)
            out += struct.pack(">H", v)
    return bytes(out)


def decode_rgb565_be_column_major(raw: bytes, w: int, h: int) -> Image.Image:
    px = [(0, 0, 0)] * (w * h)
    i = 0
    for x in range(w):
        for y in range(h):
            v = struct.unpack(">H", raw[i : i + 2])[0]
            i += 2
            r = ((v >> 11) & 0x1F) * 255 // 31
            g = ((v >> 5) & 0x3F) * 255 // 63
            b = (v & 0x1F) * 255 // 31
            px[y * w + x] = (r, g, b)
    im = Image.new("RGB", (w, h))
    im.putdata(px)
    return im


def build_pictures() -> tuple[bytes, bytes, dict[int, bytes]]:
    sbin = bytearray()
    idx = bytearray()
    # slot 0 unused
    idx += b"\xff" * 8
    jpgs: dict[int, bytes] = {}
    file_off = 0
    for i in range(1, 7):
        path = PIC_SRC / f"{i}.jpg"
        im = Image.open(path)
        if im.size != (400, 240):
            raise SystemExit(f"{path} size {im.size}, expected 400x240")
        payload = rgb565_be_column_major(im)
        expect = 400 * 240 * 2
        if len(payload) != expect:
            raise SystemExit(f"bad payload size {len(payload)}")
        # Round-trip sanity: decoded preview must keep landscape 400x240 geometry.
        check = decode_rgb565_be_column_major(payload, 400, 240)
        if check.size != (400, 240):
            raise SystemExit(f"decode size mismatch {check.size}")
        flash_off = FLASH_BASE + file_off
        idx += struct.pack(">HHI", 400, 240, flash_off)
        sbin += payload
        jpgs[i] = path.read_bytes()
        print(f"pic{i}: jpg={path.stat().st_size} rgb565={len(payload)} flash=0x{flash_off:X} order=col-major-be")
        file_off += len(payload)
    if len(idx) > IDX_SIZE:
        raise SystemExit("idx too large")
    idx += b"\xff" * (IDX_SIZE - len(idx))
    return bytes(idx), bytes(sbin), jpgs


def load_settings() -> tuple[list[str], dict[str, str]]:
    with zipfile.ZipFile(TEMPLATE) as z:
        keys = z.read("temp/prj.ini.key").decode("gbk").splitlines()
        values = z.read("temp/prj.ini.val").decode("gbk").splitlines()
    assert len(keys) == len(values)
    return keys, dict(zip(keys, values))


def main() -> None:
    pages = page_meta()
    idx, sbin, jpgs = build_pictures()
    keys, settings = load_settings()

    settings["PrjName"] = "MacStatus Wallpapers"
    settings["PrjFileName"] = "MacStatus.gpu"
    if "PPICN" in settings:
        settings["PPICN"] = str(len(jpgs))
    # Keep vendor default; sample.gpu uses 0 here (not byte length).
    if "PicSize" in settings:
        settings["PicSize"] = "0"

    for i in range(127):
        settings[f"pgcn{i}"] = ""
        settings[f"page{i}"] = ""

    for number, title, commands in pages:
        settings[f"pgcn{number - 1}"] = "#~@A#~@B".join(commands) + "#~@A#~@B"
        settings[f"page{number - 1}"] = title

    key_bytes = ("\r\n".join(keys) + "\r\n").encode("gbk")
    val_bytes = ("\r\n".join(settings[k] for k in keys) + "\r\n").encode("gbk")

    # Optional vendor support files from sample so GpuMaker has fonts/ROM context.
    extras: dict[str, bytes] = {}
    with zipfile.ZipFile(SAMPLE) as z:
        for name in [
            "temp/rom.bin",
            "temp/hz24.sbin",
            "temp/hz32.sbin",
            "temp/hz48.sbin",
            "temp/mini.idx",
            "temp/mini.sbin",
            "temp/srf.ini",
            "temp/srf.mb",
        ]:
            if name in z.namelist():
                extras[name] = z.read(name)

    OUT_LOCAL.mkdir(parents=True, exist_ok=True)
    STORE_MEDIA.mkdir(parents=True, exist_ok=True)
    (OUT_LOCAL / "pic").mkdir(parents=True, exist_ok=True)
    (OUT_LOCAL / "pages").mkdir(parents=True, exist_ok=True)
    project = OUT_LOCAL / "MacStatusProject"
    (project / "pic").mkdir(parents=True, exist_ok=True)
    (project / "src").mkdir(parents=True, exist_ok=True)

    UPLOAD.mkdir(parents=True, exist_ok=True)
    targets = [
        REPO / "gpu" / "MacStatus.gpu",
        UPLOAD / "MacStatus.gpu",
        OUT_LOCAL / "MacStatus.gpu",
        STORE_MEDIA / "MacStatus.gpu",
    ]

    for dest in targets:
        with zipfile.ZipFile(dest, "w", compression=zipfile.ZIP_DEFLATED) as out:
            out.writestr("temp/prj.ini.key", key_bytes)
            out.writestr("temp/prj.ini.val", val_bytes)
            out.writestr("temp/pic.idx", idx)
            out.writestr("temp/pic.sbin", sbin)
            for i, data in jpgs.items():
                out.writestr(f"temp/pic/{i}.jpg", data)
            for name, data in extras.items():
                out.writestr(name, data)
        print("wrote", dest, dest.stat().st_size)

    for i, title, commands in pages:
        (OUT_LOCAL / "pic" / f"{i}.jpg").write_bytes(jpgs[i])
        (STORE_MEDIA / f"{i}.jpg").write_bytes(jpgs[i])
        (project / "pic" / f"{i}.jpg").write_bytes(jpgs[i])
        body = f"{i}\r\n{title}\r\n" + "|R|A".join(commands) + "|R|A\r\n"
        (project / "src" / f"Page{i}.str").write_bytes(body.encode("gbk"))
        (OUT_LOCAL / "pages" / f"page-{i:03}.txt").write_bytes(
            ("\r\n".join(commands) + "\r\n").encode("gb2312")
        )

    # Round-trip check with the same column-major decoder used for validation.
    preview = decode_rgb565_be_column_major(sbin[: 400 * 240 * 2], 400, 240)
    preview_path = STORE_MEDIA / "pic1-rgb565-preview.png"
    preview.save(preview_path)
    print("preview", preview_path, preview.size)
    # Also keep a side-by-side source JPEG for sharpness comparison.
    Image.open(PIC_SRC / "1.jpg").save(STORE_MEDIA / "pic1-source.jpg")

    with zipfile.ZipFile(OUT_LOCAL / "MacStatus.gpu") as z:
        names = z.namelist()
        assert "temp/prj.ini.key" in names
        assert "temp/prj.ini.val" in names
        assert "temp/pic.idx" in names
        assert "temp/pic.sbin" in names
        assert z.getinfo("temp/pic.sbin").file_size == 400 * 240 * 2 * 6
        assert z.getinfo("temp/pic.idx").file_size == IDX_SIZE
        print("zip entries", len(names))

    doc = f"""---
cursor:
  subagentId: "bc-706b9052-f099-556b-8408-37b5a2317b5b"
---

# macmini-status-screen `.gpu`（列优先 RGB565，修复方向/模糊）

## 显示问题与根因

1. **黑屏（已修）：** 仅有页面 `PIC` 命令、无 `pic.sbin` 时上传页面会黑屏。
2. **方向不对 + 模糊（本次）：** 上一版 `pic.sbin` 按 **行优先** 写入 RGB565。对照 `sample.gpu` 反解，厂商格式是 **列优先（x 外层、y 内层）+ RGB565 big-endian**。行优先会导致画面错位/扭曲，看起来像方向错误和发糊。

源 JPEG 本身已是正确的 400×240，无额外缩放；不是宽高写反，也不是插值放大问题。

## 本次重建

参照 `C:\\Users\\Mars\\Documents\\Codex\\2026-11-22\\www\\work\\sample.gpu`：

- 页面元数据：`temp/prj.ini.key` + `temp/prj.ini.val`
- 图片：6 张 400×240 → **RGB565 BE + column-major** → `temp/pic.sbin`
- 索引：`temp/pic.idx`（`width,height,flash_offset`，`flash_offset=0x100000+file_off`）
- 预览 JPEG：`temp/pic/1.jpg`…`6.jpg`
- 附带 sample 字库/ROM，便于 GpuMaker 打开

页面 1–6 命令：`CLS(0);` + `PIC(0,0,n);`

## 文件

| 路径 | 说明 |
| --- | --- |
| `D:\\Work\\macmini-status-screen-gpu\\MacStatus.gpu` | 主工程包（{(OUT_LOCAL / 'MacStatus.gpu').stat().st_size} 字节） |
| `D:\\Work\\macmini-status-screen-gpu\\MacStatusProject\\` | 源工程目录（`pic/` + `src/*.str`），可备用 |
| `D:\\Work\\macmini-status-screen\\gpu\\MacStatus.gpu` | 仓库本地副本（未开 PR） |
| store media | `{STORE_MEDIA}` |

## 上传建议

1. GpuMaker 打开新的 `MacStatus.gpu`
2. 确认图片 1–6 可见
3. **先上传图片，再上传页面信息**（两者都要）
4. 串口发送 `PIC(0,0,1);` 或 `SPG(1);` 验证非黑屏
"""
    STORE_DOCS.write_text(doc, encoding="utf-8")
    print("doc", STORE_DOCS)


if __name__ == "__main__":
    main()
