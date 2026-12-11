import Darwin
import Foundation

/// Draws the 400×240 panel. Text uses DS12/DS16 with SBC set to the surface
/// color, so glyphs blend in instead of LABL painting an opaque box.
final class SerialPanel {
    private static let ringSteps = 48
    private static let ringCell = 68
    /// 9 frames × 5 rows → 612×340 sheets (fits GPU400X240_8M). Hub % is live via paintRingPercent.
    /// Do not raise frame count without keeping pic width compatible with flashed ICON sheets —
    /// ICON(xs=frames) against a narrower flash (or truncated 8M payload) mis-slices cells and stacks rings.
    private static let ringFrames = 9
    /// Flashed ICON sheets (pic 7–12) are cropped per fixed slot X. Row must match that hole.
    private static let ringSlotXs = [52, 126, 200, 274, 348]
    private static let ringIconRows = 5
    private let queue = DispatchQueue(label: "macstatus.serial")
    private var fd: Int32 = -1
    private var port: String?
    private var rings: [String: Int] = [:]
    private var lastSnap: Snapshot?
    private var prefs = ScreenPrefs()
    private var theme = ScreenTheme.palette[0]
    private var ready = false
    private var scroll = 0
    private var picture = 1
    private var useLayer = false
    private var ringIcons = true
    private var glyphs: [String: Glyph] = [:]
    private var inks: [String: (label: Int, value: Int)] = [:]

    private struct Glyph {
        var x: Int
        var y: Int
        var w: Int
        var h: Int
        var text: String
        var color: Int
        var bg: Int
        var size: Int
    }
    private(set) var frames = 0
    private(set) var fails = 0
    private(set) var lastError = ""

    var isOpen: Bool { fd >= 0 }

    func connect(_ path: String, picture: Int) {
        self.picture = picture
        queue.async {
            self.closeLocked()
            self.fd = self.openPort(path)
            if self.fd < 0 {
                self.lastError = "无法打开 \(path)"
                return
            }
            self.port = path
            self.resetCanvasLocked()
            self.fails = 0
            self.lastError = ""
            self.setup()
            self.ready = true
            self.applyTheme(self.theme, clear: false)
            self.showWallpaperLocked()
            if let snap = self.lastSnap {
                self.draw(snap)
            }
        }
    }

    func showPicture(_ id: Int) {
        queue.async {
            guard self.fd >= 0, self.picture != id else {
                self.picture = id
                return
            }
            self.picture = id
            self.rings.removeAll()
            self.glyphs.removeAll()
            self.showWallpaperLocked()
            if let snap = self.lastSnap {
                self.draw(snap)
            }
        }
    }

    func disconnect() {
        queue.async { self.closeLocked() }
    }

    func push(_ snap: Snapshot, prefs: ScreenPrefs, theme: ScreenTheme) {
        queue.async {
            let layoutChanged = prefs.mode != self.prefs.mode || theme != self.theme
            self.prefs = prefs
            self.theme = theme
            self.lastSnap = snap
            guard self.fd >= 0 else { return }
            if !self.ready {
                self.setup()
                self.ready = true
            }
            if layoutChanged {
                self.rings.removeAll()
                self.glyphs.removeAll()
                self.inks.removeAll()
                self.ringIcons = true
                self.applyTheme(theme, clear: false)
                self.prepareInks()
                self.showWallpaperLocked()
            }
            self.draw(snap)
            self.frames += 1
        }
    }

    private func applyTheme(_ theme: ScreenTheme, clear: Bool) {
        go("SCC(8,\(rgb(theme.panel.r, theme.panel.g, theme.panel.b)));")
        go("SCC(9,\(rgb(theme.bg.r, theme.bg.g, theme.bg.b)));")
        if clear {
            go("CLS(9);")
            rings.removeAll()
            glyphs.removeAll()
        }
    }

    private func prepareInks() {
        let bright: [(Int, Int, Int)] = [
            (255, 99, 132), (255, 159, 64), (255, 205, 86), (120, 220, 140),
            (80, 200, 220), (90, 150, 255), (180, 120, 255), (255, 130, 200),
            (255, 180, 120), (160, 255, 190), (255, 230, 140), (140, 190, 255),
        ]
        for (offset, color) in bright.enumerated() {
            go("SCC(\(20 + offset),\(rgb(color.0, color.1, color.2)));")
        }
        var order = Array(0..<bright.count)
        order.shuffle()
        for (index, metric) in Metric.allCases.enumerated() {
            let a = 20 + order[index % order.count]
            let b = 20 + order[(index + 3) % order.count]
            inks[metric.rawValue] = (a == b ? 21 : a, b)
        }
    }

    private func closeLocked() {
        if fd >= 0 { close(fd) }
        fd = -1
        port = nil
        resetCanvasLocked()
    }

    /// Drop cached glyphs. The panel is blank after CLS/BPIC, so the next draw must paint everything.
    private func resetCanvasLocked() {
        rings.removeAll()
        glyphs.removeAll()
        inks.removeAll()
        scroll = 0
        useLayer = false
        ringIcons = true
        ready = false
    }

    private func openPort(_ path: String) -> Int32 {
        let fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        if fd < 0 { return -1 }
        var attrs = termios()
        tcgetattr(fd, &attrs)
        attrs.c_iflag = 0
        attrs.c_oflag = 0
        attrs.c_lflag = 0
        attrs.c_cflag = tcflag_t(CS8 | CREAD | CLOCAL)
        withUnsafeMutableBytes(of: &attrs.c_cc) { raw in
            raw[16] = 0
            raw[17] = 0
        }
        tcsetattr(fd, TCSANOW, &attrs)
        var speed: UInt32 = 115200
        ioctl(fd, 0x80045402, &speed)
        var bits: UInt32 = 0
        ioctl(fd, 0x4004746A, &bits)
        bits &= ~UInt32(0x2 | 0x4)
        ioctl(fd, 0x8004746D, &bits)
        return fd
    }

    @discardableResult
    private func go(_ cmd: String) -> Bool {
        guard fd >= 0 else { return false }
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        var data = cmd.data(using: enc) ?? Data(cmd.utf8)
        data.append(contentsOf: [0x0d, 0x0a])
        data.withUnsafeBytes { buf in
            if let base = buf.baseAddress { _ = Darwin.write(fd, base, buf.count) }
        }
        let ok = readOK()
        if !ok { fails += 1 }
        return ok
    }

    /// Wallpaper covers the lower text area. No CLS/BOXF color fill there.
    private func showWallpaperLocked() {
        if go("BPIC(1,0,0,\(picture));") {
            useLayer = true
        } else {
            useLayer = false
            go("PIC(0,0,\(picture));")
        }
    }

    /// Put the wallpaper pixels back under a changed glyph. Never paint color 9.
    private func restoreWallpaper(x: Int, y: Int, w: Int, h: Int) {
        let width = max(1, w)
        let height = max(1, h)
        if useLayer, go("CPIC(\(x),\(y),\(picture),\(x),\(y),\(width),\(height));") {
            return
        }
    }

    private func ptext(_ value: String, x: Int, y: Int, color: Int, size: Int) {
        let clean = value.replacingOccurrences(of: "'", with: "").prefix(24)
        let op = size <= 12 ? "PS12" : "PS16"
        go("\(op)(1,\(x),\(y),'\(clean)',\(color),0,0);")
    }

    private func readOK() -> Bool {
        let deadline = Date().addingTimeInterval(0.6)
        var acc = Data()
        while Date() < deadline {
            var tmp = [UInt8](repeating: 0, count: 256)
            let n = Darwin.read(fd, &tmp, tmp.count)
            if n > 0 {
                acc.append(contentsOf: tmp.prefix(n))
                if acc.range(of: Data("OK".utf8)) != nil { return true }
            } else {
                usleep(4000)
            }
        }
        return false
    }

    private func setup() {
        go("STDM;")
        usleep(300_000)
        go("DR0;")
        let colors: [(Int, Int)] = [
            (1, rgb(232, 236, 240)),
            (2, rgb(120, 132, 148)),
            (3, rgb(0, 186, 214)),
            (4, rgb(232, 148, 48)),
            (5, rgb(56, 196, 110)),
            (7, rgb(232, 72, 72)),
            (8, rgb(28, 34, 42)),
            (9, rgb(18, 22, 28)),
            (10, rgb(48, 58, 70)),
            (11, rgb(42, 52, 64)),
            (12, rgb(12, 14, 18)),
        ]
        for (index, color) in colors {
            go("SCC(\(index),\(color));")
        }
        go("SBC(9);")
        go("CLS(9);")
    }

    private func rgb(_ r: Int, _ g: Int, _ b: Int) -> Int {
        ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
    }

    /// Glyphs only. SBC matches the flat surface under the text so empty pixels
    /// do not paint a contrasting box over the rings.
    private func text(_ value: String, x: Int, y: Int, color: Int, size: Int, bg: Int) {
        let clean = value.replacingOccurrences(of: "'", with: "").prefix(24)
        go("SBC(\(bg));")
        let op = size <= 12 ? "DS12" : "DS16"
        go("\(op)(\(x),\(y),'\(clean)',\(color));")
    }

    /// Redraw one string only when it changed, clearing just its previous pixels.
    private func put(_ id: String, _ value: String, x: Int, y: Int, maxW: Int, color: Int, size: Int, bg: Int, transparent: Bool = false) {
        let shown = fit(value, maxW, size)
        let drawn = max(1, width(shown, size: size))
        let field = max(drawn, maxW)
        let next = Glyph(x: x, y: y, w: field, h: size, text: shown, color: color, bg: bg, size: size)
        if let prev = glyphs[id], prev.text == shown, prev.color == color, prev.x == x, prev.y == y, prev.bg == bg, prev.w == field {
            return
        }
        if let prev = glyphs[id] {
            // Union of old/new rects — centered captions shift x when the title width changes.
            let left = min(prev.x, x)
            let right = max(prev.x + prev.w, x + field)
            let clearH = max(prev.h, size)
            if transparent {
                restoreWallpaper(x: left, y: prev.y, w: max(1, right - left), h: clearH)
            } else {
                go("BOXF(\(left),\(prev.y),\(right),\(prev.y + clearH - 1),\(prev.bg));")
            }
        }
        if !shown.isEmpty {
            if transparent && useLayer {
                ptext(shown, x: x, y: y, color: color, size: size)
            } else {
                text(shown, x: x, y: y, color: color, size: size, bg: bg)
            }
        }
        glyphs[id] = next
    }

    private func marquee(_ value: String, x: Int, y: Int, maxW: Int, color: Int, size: Int, bg: Int) {
        guard maxW > 16 else { return }
        let source = value.isEmpty ? " " : value + "    "
        let chars = Array(source)
        if chars.isEmpty { return }
        scroll = (scroll + 1) % chars.count
        var shown = ""
        var used = 0
        var index = scroll
        while used < maxW {
            let ch = String(chars[index % chars.count])
            let dw = width(ch, size: size)
            if used + dw > maxW { break }
            shown += ch
            used += dw
            index += 1
            if index - scroll > chars.count { break }
        }
        go("BOXF(\(x),\(y),\(x + maxW),\(y + size - 1),\(bg));")
        text(shown, x: x, y: y, color: color, size: size, bg: bg)
    }

    private func draw(_ snap: Snapshot) {
        if inks.isEmpty { prepareInks() }
        if glyphs["bar"] == nil {
            go("BOXF(0,0,399,34,8);")
            glyphs["bar"] = Glyph(x: 0, y: 0, w: 400, h: 34, text: "bar", color: 8, bg: 8, size: 16)
        }
        let hdmi = snap.hdmi ? "HDMI 已接" : "HDMI 未接"
        let hdmiW = width(hdmi, size: 16)
        let hdmiX = 390 - hdmiW
        let host = prefs.style(for: .host) == .off ? "" : snap.host
        put("host", host, x: 8, y: 8, maxW: 150, color: ink("host", label: false), size: 16, bg: 8)
        let hostW = host.isEmpty ? 0 : width(fit(host, 150, 16), size: 16)
        let marqueeX = 8 + hostW + 12
        let marqueeW = hdmiX - marqueeX - 12
        marquee(snap.hardwareLine, x: marqueeX, y: 10, maxW: marqueeW, color: ink(snap.hardwareLine, label: false), size: 12, bg: 8)
        put("hdmi", hdmi, x: hdmiX, y: 8, maxW: hdmiW + 4, color: snap.hdmi ? 5 : ink("hdmi", label: true), size: 16, bg: 8)

        let cursor = 168
        let cy = 88
        // Match host/draw.go: visual ring radius 32 → caption sits at cy+radius+4.
        let ringRadius = 32
        let gauges = gaugeItems(snap)
        let holes = gaugeHoles(gauges.count)
        for (index, item) in gauges.enumerated() {
            let cx = holes[index]
            // Sheet rows were cropped at ringSlotXs; ICON row must follow the hole, not the metric.
            guard let iconRow = Self.ringSlotXs.firstIndex(of: cx) else { continue }
            // Always prefer flashed antialiased ICON rings (pic 7–12). No vector CIRF fallback.
            _ = showRingIcon(key: item.key, row: iconRow, cx: cx, cy: cy, pct: item.pct)
            // Live hub % even if ICON retries later — sheets are arc-only.
            let label = String(format: "%.0f%%", item.pct)
            paintRingPercent(key: item.key, cx: cx, cy: cy, value: label, color: ink(item.key, label: false))
            // Center caption under the ring (Windows: cx - width(title)/2). Do not left-align
            // into a fixed cx-32 slot — short titles like "CPU" then sit left of the hub.
            let title = item.title
            let capX = cx - width(title, size: 12) / 2
            put("cap-\(item.key)", title, x: capX, y: cy + ringRadius + 4, maxW: 48, color: ink(item.key, label: true), size: 12, bg: 9)
        }

        let rows = textItems(snap)
        let font = 16
        let rowH = 22
        let labelLane = 64
        let gap = 8
        let columns = [(x: 8, w: 188), (x: 208, w: 184)]
        let maxRows = max(0, (236 - cursor) / rowH)
        for (index, row) in rows.prefix(maxRows * columns.count).enumerated() {
            let column = columns[index % columns.count]
            let line = index / columns.count
            let x = column.x
            let y = cursor + line * rowH
            let label = fit(row.0, labelLane, font)
            let valueX = x + labelLane + gap
            let valueW = max(24, column.w - labelLane - gap)
            let id = "t\(index)"
            put("l\(id)", label, x: x, y: y, maxW: labelLane, color: ink(row.0, label: true), size: font, bg: 9, transparent: true)
            put("v\(id)", row.1, x: valueX, y: y, maxW: valueW, color: ink(row.0, label: false), size: font, bg: 9, transparent: true)
        }
    }

    private func ink(_ key: String, label: Bool) -> Int {
        if let pair = inks[key] { return label ? pair.label : pair.value }
        var hasher = Hasher()
        hasher.combine(key)
        let index = 20 + abs(hasher.finalize()) % 12
        return label ? index : 20 + (index + 5) % 12
    }

    private func gaugeHoles(_ count: Int) -> [Int] {
        let all = Self.ringSlotXs
        switch min(max(count, 1), all.count) {
        case 1: return [all[2]]
        case 2: return [all[1], all[3]]
        case 3: return [all[0], all[2], all[4]]
        case 4: return [all[0], all[1], all[3], all[4]]
        default: return all
        }
    }

    private func gaugeItems(_ snap: Snapshot) -> [(key: String, title: String, pct: Double, color: Int)] {
        let colors = [3, 4, 5, 1]
        return Metric.allCases.enumerated().compactMap { offset, metric in
            guard prefs.style(for: metric) == .gauge else { return nil }
            return (metric.rawValue, metric.title, percent(metric, snap), colors[offset % colors.count])
        }.prefix(ScreenPrefs.gaugeLimit).map { $0 }
    }

    private func textItems(_ snap: Snapshot) -> [(String, String)] {
        var rows: [(String, String)] = []
        let shownGauges = Set(Metric.allCases.filter { prefs.style(for: $0) == .gauge }.prefix(ScreenPrefs.gaugeLimit))
        for metric in Metric.allCases where prefs.style(for: metric) == .text || (prefs.style(for: metric) == .gauge && !shownGauges.contains(metric)) {
            if metric == .battery {
                if snap.batteries.isEmpty {
                    rows.append(("外设", "无"))
                } else {
                    for battery in snap.batteries.prefix(4) {
                        rows.append((battery.kind, "\(short(battery.name)) \(battery.label)"))
                    }
                }
            } else {
                rows.append((metric.title, textValue(metric, snap)))
            }
        }
        return rows
    }

    private func percent(_ metric: Metric, _ snap: Snapshot) -> Double {
        switch metric {
        case .cpu: return snap.cpu
        case .gpu: return snap.gpu
        case .memory: return snap.memPercent
        case .disk: return snap.diskPercent
        case .swap: return snap.swapPercent
        case .battery:
            let values = snap.batteries.compactMap(\.percent)
            return values.isEmpty ? 0 : Double(values.min() ?? 0)
        case .net: return snap.netPercent
        default: return 0
        }
    }

    private func textValue(_ metric: Metric, _ snap: Snapshot) -> String {
        switch metric {
        case .cpu: return String(format: "%.0f%%", snap.cpu)
        case .gpu: return String(format: "%.0f%%", snap.gpu)
        case .memory: return "\(snap.memUsed)/\(snap.memTotal)"
        case .disk: return String(format: "%.0f%%", snap.diskPercent)
        case .swap: return String(format: "%.0f%%", snap.swapPercent)
        case .battery: return snap.batteries.isEmpty ? "无" : snap.batteries.map { "\($0.kind)\($0.label)" }.joined(separator: " ")
        case .host: return snap.host
        case .model: return snap.model
        case .uptime: return snap.uptime
        case .pressure: return snap.pressure
        case .net: return String(format: "↓%.1f ↑%.1f", snap.downMbps, snap.upMbps)
        case .diskIO: return String(format: "%.1f/%.1f", snap.readMBps, snap.writeMBps)
        case .load: return String(format: "%.1f %.1f %.1f", snap.load[0], snap.load[1], snap.load[2])
        case .ip: return snap.ip
        case .top: return "\(short(snap.topName)) \(String(format: "%.0f%%", snap.topCPU))"
        case .cores: return "\(snap.coresCount)"
        }
    }

    private func short(_ name: String) -> String {
        if width(name, size: 12) <= 90 { return name }
        return String(name.prefix(8))
    }

    /// One ICON replaces the whole ring. Returns false when the sheet is not in flash yet.
    /// Cache key includes hole X so a metric that moves after 副屏项目切换 is redrawn.
    private func showRingIcon(key: String, row: Int, cx: Int, cy: Int, pct: Double) -> Bool {
        let clamped = min(100, max(0, pct))
        var frame = Int((clamped / 100 * Double(Self.ringFrames - 1)).rounded())
        frame = min(Self.ringFrames - 1, max(0, frame))
        let cacheKey = "\(key)@\(cx)"
        if rings[cacheKey] == frame { return true }
        let origin = Self.ringCell / 2
        let index = row * Self.ringFrames + frame
        let pic = 6 + picture
        if go("ICON(\(cx - origin),\(cy - origin),\(pic),\(Self.ringFrames),\(Self.ringIconRows),\(index));") {
            rings[cacheKey] = frame
            glyphs["gv-\(key)"] = nil
            ringIcons = true
            return true
        }
        // Keep retrying ICON on later frames; never fall back to vector CIRF rings.
        rings[cacheKey] = nil
        return false
    }

    /// Exact % on the ICON hub. Must use DS12 on the same plane as ICON — PS12(layer 1)
    /// sits under the ICON blit after BPIC, so the digits never show.
    private func paintRingPercent(key: String, cx: Int, cy: Int, value: String, color: Int) {
        let id = "gv-\(key)"
        let hubR = 18
        let ty = cy - 6
        let tx = cx - width(value, size: 12) / 2
        // bg 8 matches the solid hub disc; color 1 stays readable on every wallpaper.
        let ink = color >= 20 ? color : 1
        let next = Glyph(x: tx, y: ty, w: max(24, width(value, size: 12)), h: 12, text: value, color: ink, bg: 8, size: 12)
        if let prev = glyphs[id], prev.text == value, prev.color == ink, prev.x == next.x, prev.y == next.y {
            return
        }
        go("CIRF(\(cx),\(cy),\(hubR),8);")
        text(value, x: tx, y: ty, color: ink, size: 12, bg: 8)
        glyphs[id] = next
    }

    private func ringDot(_ cx: Int, _ cy: Int, _ radius: Int, _ stroke: Int, _ step: Int, _ color: Int) {
        let mid = Double(radius) - Double(stroke) / 2
        let ang = -Double.pi / 2 + (Double(step) + 0.5) * (2 * Double.pi / Double(Self.ringSteps))
        let x = Int((Double(cx) + mid * cos(ang)).rounded())
        let y = Int((Double(cy) + mid * sin(ang)).rounded())
        go("CIRF(\(x),\(y),3,\(color));")
    }

    /// First paint builds the disc once. Later updates only add or erase arc dots, so the ring does not flash.
    private func ring(_ key: String, cx: Int, cy: Int, radius: Int, color: Int, pct: Double) {
        let clamped = min(100, max(0, pct))
        let label = String(format: "%.0f%%", clamped)
        let stroke = 6
        let inner = radius - stroke - 2
        var steps = Int((Double(Self.ringSteps) * clamped / 100).rounded())
        if clamped >= 1 && steps < 1 { steps = 1 }
        if steps > Self.ringSteps { steps = Self.ringSteps }
        if rings[key] == nil {
            go("CIRF(\(cx),\(cy),\(radius),11);")
            if inner > 6 { go("CIRF(\(cx),\(cy),\(inner),8);") }
            if steps > 0 {
                for n in 0..<steps { ringDot(cx, cy, radius, stroke, n, color) }
            }
            if inner > 6 { go("CIRF(\(cx),\(cy),\(inner),8);") }
            rings[key] = steps
        } else if let prev = rings[key], steps > prev {
            for n in prev..<steps { ringDot(cx, cy, radius, stroke, n, color) }
            rings[key] = steps
        } else if let prev = rings[key], steps < prev {
            for n in steps..<prev { ringDot(cx, cy, radius, stroke, n, 11) }
            rings[key] = steps
        }
        let id = "gv-\(key)"
        if glyphs[id]?.text != label {
            if let prev = glyphs[id] {
                go("BOXF(\(prev.x),\(prev.y),\(prev.x + prev.w),\(prev.y + prev.h - 1),8);")
            }
            let tx = cx - width(label, size: 12) / 2
            text(label, x: tx, y: cy - 6, color: 1, size: 12, bg: 8)
            glyphs[id] = Glyph(x: tx, y: cy - 6, w: width(label, size: 12), h: 12, text: label, color: 1, bg: 8, size: 12)
        }
    }

    private func fit(_ value: String, _ maxW: Int, _ size: Int) -> String {
        var shown = value
        while width(shown, size: size) > maxW, !shown.isEmpty {
            shown.removeLast()
        }
        return shown
    }

    private func width(_ s: String, size: Int) -> Int {
        let han = size
        let ascii = size / 2
        var n = 0
        for scalar in s.unicodeScalars {
            n += scalar.value > 127 ? han : ascii
        }
        return n
    }
}
