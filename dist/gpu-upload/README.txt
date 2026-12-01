MacStatus secondary-screen flash package
========================================

Black screen cause:
- Uploading a project-only zip (MacStatus/pic + src) or pages with PIC() but WITHOUT pic.sbin image flash data results in a black screen.

This MacStatus.gpu includes:
- temp/prj.ini.key + temp/prj.ini.val (GpuMaker project metadata)
- temp/pic.idx + temp/pic.sbin (6x 400x240, RGB565 big-endian + column-major)
- temp/pic/1.jpg ... 6.jpg (previews)
- fonts/ROM from sample.gpu (so GpuMaker opens cleanly)

Upload steps (GpuMaker):
1. Open MacStatus.gpu in this folder
2. Confirm pictures 1-6 are visible
3. Upload IMAGES first, then PAGE info (both required)
4. Serial check: PIC(0,0,1); or SPG(1);

Rebuild:
  python screen-preview\rebuild_flash_gpu.py
