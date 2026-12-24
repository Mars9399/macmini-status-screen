# macmini-status-screen

Mars Xu 的 Mac mini 状态副屏项目：主机通过 **USART 串口** 驱动 400×240 副屏（含 SHMICTRL-36AP-TP / 36aptp 触摸屏）显示 CPU / GPU / 内存 / 磁盘 / 网络等指标。

本仓库同时包含：

| 组件 | 路径 | 说明 |
| --- | --- | --- |
| Mac 宿主（Swift） | `macstatus/Sources/`（入口 `MacStatusApp.swift`、布局 `PanelLayout.swift`、串口协议 `PanelWire.swift`、绘制 `SerialPanel.swift`） | 主用 Mac 端；产出 `MacStatus.app`。几何按 400×240；协议命令与触摸帧集中在 `PanelWire` |
| Windows GUI（Rust / egui） | `windows-gui/`（包名 `macstatus-windows`） | 主窗口镜像面板，设定页对齐 Mac |
| Windows / Linux 引擎（Go） | `host/`（模块 `usartstatus`） | 采集指标并写串口；Windows 下由 GUI 拉起 `usart-status.exe` |
| 屏端工程 / 闪存包 | `gpu/`、`dist/gpu-upload/` | GpuMaker `.gpu` 与壁纸源 |
| 辅助脚本 | `screen-preview/` | 预览、圆环表、重建可上传 `.gpu` |

遗留：`macstatus/` 下 Python 与 `host/gui_windows.py` 仅作备份，不是当前发布入口。

公开仓库：<https://github.com/Mars9399/macmini-status-screen>  
另有自建 Gitea 镜像（若本地 `git remote` 指向 `v.tmsclub.com` 上的 `mars/macmini-status-screen`），与 GitHub 内容对应；勿把 token 写进文档。

许可：**[MIT](LICENSE)**（Copyright © 2026 Mars Xu）。

### 当前已发布行为（摘要）

- **Windows 空闲 CPU**：egui 用后台 1Hz 唤醒，避免每帧 `request_repaint_after` 连环重绘；GPU 用进程内 PDH（不再周期性 spawn PowerShell `Get-Counter`）；托盘隐藏时几乎不画桌面。
- **单实例**：`macstatus-windows` / `usart-status` 各用命名互斥；二次启动 GUI 会聚焦已有窗口（含托盘恢复），二次引擎直接退出以免抢串口。
- **电池环**：Windows 经 `GetSystemPowerStatus` 读系统电量；设定项为「电池」（非 Mac BLE 外设列表）。
- **环心数字**：ICON 弧表 + 同平面 `CIRF` hub + `DS12` 实时 `%`（勿再用 layer-1 `PS12`，否则字被盖住）。
- **圆环 caption**：副屏项目改设后标签用同平面 `DS12` + GBK（含「电池」等）；引擎热重载 gauges/texts，设定「应用」仅在串口变更时重启引擎。
- **Mac 圆环**：负载 EMA 平滑；图集 **9 帧 / 612×340**（与 GPU400X240_8M 闪存对齐；勿盲目加到 21 帧以免重叠）。
- **托盘 / HiDPI**：最小化或关闭进托盘（无任务栏占位）；PerMonitorV2 + 恢复时固定客户区；副屏引擎与防休眠可继续跑。
- **便携包**：推荐整夹拷贝 `dist/windows-build/`（`macstatus-windows.exe` + 同目录 `usart-status.exe`，GUI 已 `+crt-static`）。

---

## 硬件与 `.gpu` 要点

- 面板型号常见为 **GPU400X240_8M**；闪存预算约 **8MB**，完整包需控制体积（大字库如 `hz48.sbin` 可按需省略）。圆环 ICON 图集保持 **9 帧**（约 612×340），与主机 `ICON(xs=9,…)` 一致。
- GpuMaker 可识别的 `.gpu` 需按 **Codex 2026-11-22** 工程模式打包（参考 `RouterScreen.gpu`）：
  - zip 内含 `temp/prj.ini.key` + `temp/prj.ini.val`（`prj.ini` 为 **GBK / CRLF**）
  - 必须带图片闪存：`temp/pic.idx`、`temp/pic.sbin`，以及页面（`src`）
  - 仅 `MacStatus/pic` + `src` 的工程 zip **不够**，上传后常黑屏
- `pic.sbin` 像素为 **RGB565、大端、列优先**（外层 `x`，内层 `y`）。行优先会表现为旋转/花屏。
- GpuMaker 上传顺序：**先上传图片，再上传页面信息**。
- 仓库内可用包：
  - `dist/gpu-upload/MacStatus.gpu`（上传用，说明见同目录 `README.txt`）
  - `gpu/MacStatus.gpu`（工程副本）
  - 壁纸 JPEG / 圆环源：`gpu/MacStatus/pic/`、`gpu/MacStatus/pic/rings/`
- 重建可上传包（需本机有 Codex 模板路径时）：

```bash
python screen-preview/rebuild_flash_gpu.py
```

串口参数：主机侧一般为 **115200 8N1**。触摸屏需同时接 TX 与 RX。Mac 宿主在 `CLS` 后发送 `TPN(0)`、按画出的环槽布隐藏 `BTN`（宽高小于 255），再 `TPN(2)`；抬笔回传 `[BN:n]`。`BTN`/`TPN(2)` 被拒时改用 `TPN(1)`，回传 `[TP:x,y]`。点环循环该槽指标；顶栏左/右切上一张/下一张壁纸；底栏左开关自动换壁纸。刷屏包以 Windows 端新产出的 `MacStatus.gpu` 为准，本 Mac 宿主改动不另打冲突 `.gpu`。

---

## 目录一览

```
macmini-status-screen/
├── MacStatus.app/          # macOS 应用包（Contents/MacOS/MacStatus）
├── macstatus/Sources/      # Swift 源码
├── native/                 # 虚拟显示器 Objective-C（无 HDMI 保活）
├── windows-gui/            # Rust egui GUI → macstatus-windows.exe
├── host/                   # Go 引擎 usart-status
├── gpu/                    # SmartLCD 工程与 raw 壁纸
├── dist/
│   ├── gpu-upload/         # 可上传 MacStatus.gpu
│   ├── windows-build/      # 推荐便携包：GUI + 引擎（发布主目录）
│   ├── windows/            # 旧包 / 安装脚本备份路径
│   └── linux/              # Linux 二进制与 systemd 单元
└── screen-preview/         # 预览与打包脚本
```

---

## Mac：编译与运行

依赖：macOS、Xcode 命令行工具（`clang` / `swiftc` / `xcrun`）。无独立 `.xcodeproj`，用命令行编译。

```bash
cd /path/to/macmini-status-screen
mkdir -p build

clang -arch arm64 -c native/vdisplay_lib.m -o build/vdisplay.o \
  -fobjc-arc -mmacosx-version-min=13.0

swiftc macstatus/Sources/*.swift build/vdisplay.o \
  -o build/MacStatus-bin \
  -sdk "$(xcrun --show-sdk-path)" \
  -target arm64-apple-macos13.0 \
  -framework AppKit -framework SwiftUI -framework IOKit \
  -framework CoreBluetooth -framework CoreGraphics -framework Foundation \
  -parse-as-library

cp build/MacStatus-bin MacStatus.app/Contents/MacOS/MacStatus
cp macstatus/Info.plist MacStatus.app/Contents/Info.plist
mkdir -p MacStatus.app/Contents/Resources
cp macstatus/AppIcon.icns MacStatus.app/Contents/Resources/AppIcon.icns
xattr -cr MacStatus.app
codesign --force --deep --sign - MacStatus.app

open "$(pwd)/MacStatus.app"
```

启动后应用会枚举 `/dev/cu.usbserial*`、`/dev/cu.usbmodem*`，选中第一个可用口并尝试打开副屏。也可在界面里手动选串口。面板几何为 **400×240**。绘图仍用 UsartGPU 语句（`STDM` / `PIC` / `ICON` / `DS12`，115200 8N1，应答 `OK`）。`CLS` 后会重布隐藏热区 `BTN` + `TPN(2)`；抬笔回传 `[BN:n]`（失败则 `[TP:x,y]`）。点环槽循环该槽指标；顶栏左/右为上/下一张壁纸；底栏左开关壁纸轮换；底栏右或空白为下一张壁纸。触摸版必须同时接 TX 与 RX。

串口示例：

```text
/dev/cu.usbserial-3110
/dev/cu.usbserial-*
```

（CH340 / USB-UART 常见为 `cu.usbserial-*`。）

---

## Windows：编译与运行

推荐路径：**Rust GUI** + **Go 引擎**。GUI 负责设定与镜像预览，引擎负责实际串口写屏。

### 1. 编译 Go 引擎

```bat
cd host
set GOOS=windows
set GOARCH=amd64
go build -o ..\dist\windows-build\usart-status.exe .
```

也可把产物放到 `dist\windows\usart-status.exe`（仓库已带预编译时可直接用）。GUI 查找顺序：

1. **同目录** `usart-status.exe`（便携：只拷 `dist\windows-build` 即可）
2. `dist/windows-build/usart-status.exe`（完整仓库）
3. `dist/windows/usart-status.exe`

### 2. 编译 Rust GUI

```bat
cd windows-gui
cargo build --release
copy /Y target\release\macstatus-windows.exe ..\dist\windows-build\macstatus-windows.exe
```

产物默认复制到 `dist\windows-build\`。Release 使用 `+crt-static`，目标机一般不需要再装 VC 运行库。

### 3. 运行

**推荐：** 整夹拷贝 `dist\windows-build\` 到任意 PC，双击 `macstatus-windows.exe` → 设定 → 选串口 → 「副屏开」。  
完整仓库下也可解析 `gpu/MacStatus/pic/*.jpg` 做壁纸预览。快捷方式：

```bat
dist\windows\UsartStatus-GUI.bat
```

**托盘最小化：** 点击窗口最小化或关闭按钮时，主窗口会隐藏且**不占用任务栏占位**，图标出现在任务栏最右侧通知区域（系统托盘）。左键单击 / 双击托盘图标，或右键菜单选「显示」可恢复窗口（托盘回调内直接 `ShowWindow` / `WINDOWPLACEMENT`，避免隐藏 HWND 收不到 egui 重绘）；选「退出」才真正结束程序。PE 嵌入 PerMonitorV2 DPI 清单，恢复时重申客户区 `816×536`，避免最小化→隐藏后出现极低分辨率窗口。最小化到托盘期间，串口写屏引擎与防休眠保持运行。

**单实例：** 再开一次 `macstatus-windows.exe` 不会起第二进程，而是聚焦已有窗口；`usart-status.exe` 同样单实例，避免双引擎抢串口。

**指标：** 环心 `%` 走 `CIRF`+`DS12`；圆环下方 caption 同平面 `DS12`（GBK，含「电池」）；「电池」读取 `GetSystemPowerStatus`（无电池机器显示「无」）。改副屏项目后引擎热重载布局，不必整进程重启。

仅跑引擎（无 GUI）时：

```bat
dist\windows-build\usart-status.exe -config dist\windows-build\gui-config.json
```

或使用旧路径 `dist\windows\usart-status.exe -config dist\windows\config.json`，或运行 `dist\windows\install.bat`（复制到 `%LOCALAPPDATA%\UsartStatus` 并注册登录启动）。

串口示例（CH340 等 USB 转串口）：

```text
COM3
COM11
COM30
```

在 GUI「设定」或 `config.json` / `gui-config.json` 的 `port` 字段填写实际端口。波特率固定 **115200**。

说明：`host\gui_windows.py` 为旧 Tk 界面，不作为当前入口。

---

## Linux（可选）

`dist/linux/` 提供 `usart-status-amd64` / `usart-status-arm64`、`config.json`、`usart-status.service` 与 `deploy-ssh.sh`。默认串口示例：`/dev/ttyUSB0`。源码同在 `host/`（`GOOS=linux`）。

---

## 屏端资源维护

| 操作 | 命令 / 路径 |
| --- | --- |
| 壁纸工程 zip（不含闪存，勿单独上传） | `python screen-preview/pack_gpu.py` |
| 可上传完整 `.gpu` | `python screen-preview/rebuild_flash_gpu.py` → `dist/gpu-upload/` |
| 圆环帧表 | `python screen-preview/make_ring_sheets.py` |
| 预览图 | `python screen-preview/render_preview.py` |

`requirements.txt` 目前主要为 `psutil`（Python 辅助路径）；重建 `.gpu` 还需要 Pillow 等本机依赖。

---

## 许可

本项目采用 [MIT License](LICENSE) 开源。

Copyright (c) 2026 Mars Xu

在遵守 MIT 条款（保留版权与许可声明）的前提下，可自由使用、修改、分发与再许可本软件；软件按「原样」提供，不附带任何担保。完整条文见仓库根目录 `LICENSE`。
