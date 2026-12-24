MacStatus GPU36ATP / 36ATP flash package (400x240, touch)
=======================================================

Black screen cause:
- Uploading a project-only zip (MacStatus/pic + src) or pages with PIC() but WITHOUT pic.sbin image flash data results in a black screen.

This MacStatus.gpu includes:
- temp/prj.ini.key + temp/prj.ini.val (GpuMaker project metadata, GBK/CRLF)
- temp/pic.idx + temp/pic.sbin (pics 1-6 wallpapers 400x240 + pics 7-12 ring sheets 612x340, RGB565 big-endian + column-major)
- temp/pic/1.jpg ... 12.jpg (previews)
- fonts/ROM from sample.gpu except hz48.sbin (8MB budget)

Upload steps (GpuMaker):
1. Open MacStatus.gpu in this folder
2. Confirm pictures 1-12 are visible
3. Upload IMAGES first, then PAGE info (both required)
4. Serial check: 115200 8N1, PIC(0,0,1); or SPG(1);
5. Touch: host sends TPN(2); tap should return [BN:n]

If the panel is native SHMICTRL (not UsartGPU II), convert firmware first; do not treat this .gpu as a SHMI .sz project.

Rebuild:
  python screen-preview\rebuild_flash_gpu.py
