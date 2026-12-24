import AppKit
import CoreGraphics
import Foundation

struct WallpaperJob {
    var id: String
    var runs: [(x: Int, y: Int, x2: Int, y2: Int, color: Int)]
    var palette: [(index: Int, rgb: Int)]
}

enum WallpaperMaker {
    static let cell = 8
    private static let baseIndex = 24

    static func identity(of url: URL) -> String {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return "\(url.path)|\(modified.timeIntervalSince1970)"
    }

    static func currentURL() -> URL? {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return nil }
        return NSWorkspace.shared.desktopImageURL(for: screen)
    }

    static func previewImage(url: URL) -> NSImage? {
        NSImage(contentsOf: url)
    }

    static func make(url: URL, id: String) -> WallpaperJob? {
        guard let image = NSImage(contentsOf: url),
              let cg = cgImage(image) else { return nil }
        let width = PanelLayout.width
        let height = PanelLayout.height
        let bytesPerRow = width * 4
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let srcW = CGFloat(cg.width)
        let srcH = CGFloat(cg.height)
        let scale = max(CGFloat(width) / srcW, CGFloat(height) / srcH)
        let dw = srcW * scale
        let dh = srcH * scale
        let rect = CGRect(x: (CGFloat(width) - dw) / 2, y: (CGFloat(height) - dh) / 2, width: dw, height: dh)
        ctx.draw(cg, in: rect)
        guard let data = ctx.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)

        let cols = width / cell
        let rows = height / cell
        var grid = [Int](repeating: baseIndex, count: cols * rows)
        var used = Set<Int>()
        for row in 0..<rows {
            for col in 0..<cols {
                var r = 0, g = 0, b = 0, n = 0
                for dy in 0..<cell {
                    for dx in 0..<cell {
                        let px = (row * cell + dy) * width + (col * cell + dx)
                        let o = px * 4
                        r += Int(pixels[o])
                        g += Int(pixels[o + 1])
                        b += Int(pixels[o + 2])
                        n += 1
                    }
                }
                let index = colorIndex(r / n, g / n, b / n)
                grid[row * cols + col] = index
                used.insert(index)
            }
        }

        var runs: [(Int, Int, Int, Int, Int)] = []
        for row in 0..<rows {
            var col = 0
            let y = row * cell
            while col < cols {
                let color = grid[row * cols + col]
                var end = col + 1
                while end < cols && grid[row * cols + end] == color { end += 1 }
                runs.append((col * cell, y, end * cell - 1, y + cell - 1, color))
                col = end
            }
        }

        let palette = used.sorted().map { index -> (Int, Int) in
            let value = index - baseIndex
            let rq = value / 9
            let gq = (value / 3) % 3
            let bq = value % 3
            return (index, rgb565(level(rq), level(gq), level(bq)))
        }
        return WallpaperJob(id: id, runs: runs, palette: palette)
    }

    private static func cgImage(_ image: NSImage) -> CGImage? {
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func colorIndex(_ r: Int, _ g: Int, _ b: Int) -> Int {
        baseIndex + quant(r) * 9 + quant(g) * 3 + quant(b)
    }

    private static func quant(_ c: Int) -> Int {
        if c < 85 { return 0 }
        if c < 170 { return 1 }
        return 2
    }

    private static func level(_ q: Int) -> Int {
        [32, 128, 220][min(2, max(0, q))]
    }

    private static func rgb565(_ r: Int, _ g: Int, _ b: Int) -> Int {
        ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
    }
}
