MacStatus Windows 便携包（dist\windows-build）
==============================================

必需文件（拷到任意目录即可运行）:
  macstatus-windows.exe   — Rust GUI（设定 / 预览 / 托盘）
  usart-status.exe        — Go 副屏引擎（串口推送）

可选:
  gui-prefs.json          — 本地偏好（首次运行自动生成）
  gui-config.json         — 引擎热配置（勾选「副屏开」时写入）
  engine-stderr.log       — 引擎失败日志（排障用）

用法:
  1. 整夹拷贝本目录到目标 PC（不要只拷 GUI 一个 exe）。
  2. 插上 GPU36ATP（36ATP 触摸屏）/ USB-UART，确认设备管理器出现 COM 口；触摸需 TX+RX。
  3. 双击 macstatus-windows.exe → 设定 → 选串口 → 勾选「副屏开」。

单实例:
  再开 macstatus-windows.exe 会聚焦已有窗口，不会起第二进程。
  usart-status.exe 同样单实例，避免双引擎抢串口。

圆环标签:
  副屏项目改设后圆环下方 caption（含「电池」等中文）应保留；
  引擎热重载 gauges/texts，一般不必因改项目而重启整进程。

若「副屏开」无法勾选或勾上立刻弹回:
  - 引擎缺失: 同目录没有 usart-status.exe
  - 未选串口 / 无 COM: 安装 CH340 等驱动后点「刷新」
  - 串口打不开: 看设定页红色提示，或 engine-stderr.log
  - 旧版依赖 VC 运行库: 本包 GUI 已静态链接 CRT，一般无需再装 vcruntime

本包不依赖仓库里的 D:\Work\... 路径，也不需要源码树。
