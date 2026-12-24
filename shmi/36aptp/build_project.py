"""Build the 36APTP SHMI work tree from the official 36atp demo controls."""
from __future__ import annotations

import json
import shutil
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[1]
DEMO = Path(r"D:\Work\shmictrl-36atp-extract\work")
WORK = ROOT / "work"
PIC_SRC = REPO / "gpu" / "MacStatus" / "pic"


def attr(val):
    return {"val": val}


def label(name, x1, y1, x2, y2, text, dotm=16, cc=1, bc=63, ali=1):
    return {
        "comname": name,
        "comclass": "label",
        "attr": {
            "x1": attr(x1),
            "y1": attr(y1),
            "x2": attr(x2),
            "y2": attr(y2),
            "text": attr(text),
            "dotm": attr(dotm),
            "cc": attr(cc),
            "bc": attr(bc),
            "ali": attr(ali),
        },
    }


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
        }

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
        "lhost": label("lhost", 8, 8, 150, 28, "主机", 16, 1, 63, 0),
        "lhdmi": label("lhdmi", 340, 8, 392, 28, "HDMI", 16, 1, 63, 2),
    }
    centers = [52, 126, 200, 274, 348]
    caps = ["CPU", "GPU", "内存", "硬盘", "电池"]
    for i, (cx, cap) in enumerate(zip(centers, caps), start=1):
        page_com[f"p{i}"] = label(f"p{i}", cx - 28, 76, cx + 28, 100, "0%", 16, 1, 63, 1)
        page_com[f"c{i}"] = label(f"c{i}", cx - 28, 122, cx + 28, 140, cap, 16, 2, 63, 1)
        page_com[f"b{i}"] = button(f"b{i}", cx - 36, 52, cx + 36, 140)
    dock = [
        ("运行", "t1", "v1", 14, 164),
        ("压力", "t2", "v2", 206, 164),
        ("读写", "t3", "v3", 14, 186),
        ("负载", "t4", "v4", 206, 186),
        ("地址", "t5", "v5", 14, 208),
        ("进程", "t6", "v6", 206, 208),
    ]
    for cap, tn, vn, x, y in dock:
        page_com[tn] = label(tn, x, y, x + 56, y + 18, cap, 16, 2, 63, 0)
        page_com[vn] = label(vn, x + 60, y, x + 180, y + 18, "--", 16, 1, 63, 0)
    page_com["bwL"] = button("bwL", 0, 0, 199, 35)
    page_com["bwR"] = button("bwR", 200, 0, 399, 35)
    page_com["ba"] = button("ba", 6, 156, 199, 235)
    page_com["bn"] = button("bn", 200, 156, 393, 235)

    demo["pic"] = pic
    # Keep the demo control list. ReflushData() reads app.comlist on open.
    demo["app"]["page"] = {
        "0": {
            "name": "状态页",
            "comn": 0,
            "com": page_com,
        }
    }
    demo["ini"]["model"] = "sHMIctrl36APTP"
    demo["ini"]["ispicmake"] = 0
    # 16-dot full library only. Vector + 24/32/48/64 ASC fonts push ROM over 2MB.
    if "6" in demo.get("font", {}):
        demo["font"] = {"6": demo["font"]["6"]}
    (WORK / "project.ini").write_text(
        json.dumps(demo, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    shutil.copy2(ROOT / "page0.sc", WORK / "app1" / "page0.sc")
    print("work ready", WORK)
    for p in sorted((WORK / "pic").glob("*.jpg")):
        print(p.name, p.stat().st_size)


if __name__ == "__main__":
    main()
