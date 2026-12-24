import Darwin
import Foundation

/// Draws the 400×240 (36aptp) panel. Text uses DS12/DS16 with SBC set to the
/// surface color, so glyphs blend in instead of LABL painting an opaque box.
/// Serial opcodes live in `PanelWire`; pixel geometry lives in `PanelLayout`.
final class SerialPanel {
    private static let ringSteps = 48
    private let queue = DispatchQueue(label: "macstatus.serial")
    private let wire = PanelWire()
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
    private var touchTimer: DispatchSourceTimer?
    private var armedGaugeCount = 0
    private var touchArmed = false
    /// Non-touch panels reject TPN/BTN; skip further hotzone traffic after the first miss.
    private var touchUsable = true
    private(set) var lastTouch: PanelTouch?
    var onTouch: ((PanelTouch) -> Void)?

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
    var fails: Int { wire.fails }
    var lastError: String { wire.lastError }

    var isOpen: Bool { wire.isOpen }

    func connect(_ path: String, picture: Int) {
        self.picture = picture
        queue.async {
            self.closeLocked()
            if !self.wire.open(path) {
                self.wire.lastError = "无法打开 \(path)"
                return
            }
            self.port = path
            self.resetCanvasLocked()
            self.wire.resetFails()
            self.wire.lastError = ""
            self.setup()
            self.ready = true
            self.applyTheme(self.theme, clear: false)
            self.showWallpaperLocked()
            self.startTouchPollLocked()
            if let snap = self.lastSnap {
                self.draw(snap)
            }
            self.armHotzonesLocked()
        }
    }

    func showPicture(_ id: Int) {
        queue.async {
            guard self.wire.isOpen, self.picture != id else {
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
            self.armHotzonesLocked()
        }
    }

    func disconnect() {
        queue.async { self.closeLocked() }
    }

    /// Drain unsolicited serial bytes and dispatch decoded 400×240 touches.
    func pollTouches() {
        queue.async { self.handleTouchesLocked(self.wire.pollTouches()) }
    }

    func push(_ snap: Snapshot, prefs: ScreenPrefs, theme: ScreenTheme) {
        queue.async {
            let layoutChanged = prefs.mode != self.prefs.mode || theme != self.theme
            self.prefs = prefs
            self.theme = theme
            self.lastSnap = snap
            guard self.wire.isOpen else { return }
            let wasReady = self.ready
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
            if layoutChanged || !wasReady || !self.touchArmed {
                self.armHotzonesLocked()
            }
            self.handleTouchesLocked(self.wire.pollTouches())
            self.frames += 1
        }
    }

    private func applyTheme(_ theme: ScreenTheme, clear: Bool) {
        go(wire.cmdSetColor(8, rgb(theme.panel.r, theme.panel.g, theme.panel.b)))
        go(wire.cmdSetColor(9, rgb(theme.bg.r, theme.bg.g, theme.bg.b)))
        if clear {
            go(wire.cmdClear(9))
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
            go(wire.cmdSetColor(20 + offset, rgb(color.0, color.1, color.2)))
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
        stopTouchPollLocked()
        wire.close()
        port = nil
        resetCanvasLocked()
    }

    private func startTouchPollLocked() {
        stopTouchPollLocked()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(80), repeating: .milliseconds(80))
        timer.setEventHandler { [weak self] in
            guard let self, self.wire.isOpen else { return }
            self.handleTouchesLocked(self.wire.pollTouches())
        }
        timer.resume()
        touchTimer = timer
    }

    private func stopTouchPollLocked() {
        touchTimer?.cancel()
        touchTimer = nil
    }

    private func handleTouchesLocked(_ touches: [PanelTouch]) {
        for var touch in touches {
            if touch.hotzone == nil {
                touch.hotzone = PanelLayout.hotzone(atX: touch.x, y: touch.y, gaugeCount: armedGaugeCount)
            }
            lastTouch = touch
            onTouch?(touch)
        }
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
        touchArmed = false
        touchUsable = true
        armedGaugeCount = 0
    }

    @discardableResult
    private func go(_ cmd: String) -> Bool {
        wire.go(cmd)
    }

    /// Wallpaper covers the lower text area. No CLS/BOXF color fill there.
    private func showWallpaperLocked() {
        if go(wire.cmdBackgroundPic(picture)) {
            useLayer = true
        } else {
            useLayer = false
            go(wire.cmdPic(picture))
        }
    }

    /// Put the wallpaper pixels back under a changed glyph. Never paint color 9.
    private func restoreWallpaper(x: Int, y: Int, w: Int, h: Int) {
        let width = max(1, w)
        let height = max(1, h)
        if useLayer, go(wire.cmdCropPic(x: x, y: y, picture: picture, w: width, h: height)) {
            return
        }
    }

    private func ptext(_ value: String, x: Int, y: Int, color: Int, size: Int) {
        let clean = String(value.replacingOccurrences(of: "'", with: "").prefix(24))
        go(wire.cmdLayerText(clean, x: x, y: y, color: color, size: size))
    }

    private func setup() {
        go(wire.cmdEnterHostDraw())
        usleep(300_000)
        go(wire.cmdDirection0())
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
            go(wire.cmdSetColor(index, color))
        }
        go(wire.cmdSetBackground(9))
        go(wire.cmdClear(9))
        // CLS disables touch on GPU36ATP; caller re-arms after wallpaper.
    }

    /// CLS / wallpaper / layout reset turns touch off. Reinstall hidden BTN zones.
    private func armHotzonesLocked() {
        guard touchUsable else { return }
        // CLS / wallpaper / layout turns touch off; program zones while TPN(0).
        _ = wire.goOptional(wire.cmdTouchOff())
        let gauges = lastSnap.map { gaugeItems($0) } ?? []
        let holes = gauges.isEmpty ? [] : PanelLayout.gaugeHoles(gauges.count)
        var ok = true
        for (index, cx) in holes.enumerated() {
            let rect = PanelLayout.ringHotRect(centerX: cx)
            if !wire.goOptional(wire.cmdHotzone(index + 1, x1: rect.x1, y1: rect.y1, x2: rect.x2, y2: rect.y2)) {
                ok = false
                break
            }
        }
        if ok {
            let zones: [(Int, (x1: Int, y1: Int, x2: Int, y2: Int))] = [
                (6, PanelLayout.topLeftHot),
                (7, PanelLayout.topRightHot),
                (8, PanelLayout.dockLeftHot),
                (9, PanelLayout.dockRightHot),
            ]
            for (n, rect) in zones {
                if !wire.goOptional(wire.cmdHotzone(n, x1: rect.x1, y1: rect.y1, x2: rect.x2, y2: rect.y2)) {
                    ok = false
                    break
                }
            }
        }
        if ok, wire.goOptional(wire.cmdTouchHotzoneMode()) {
            armedGaugeCount = gauges.count
            touchArmed = true
            return
        }
        // BTN / TPN(2) rejected: fall back to coordinate reports, same as Windows.
        if wire.goOptional(wire.cmdTouchCoordMode()) {
            armedGaugeCount = gauges.count
            touchArmed = true
            return
        }
        touchUsable = false
        touchArmed = false
        armedGaugeCount = 0
    }

    private func rgb(_ r: Int, _ g: Int, _ b: Int) -> Int {
        ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
    }

    /// Glyphs only. SBC matches the flat surface under the text so empty pixels
    /// do not paint a contrasting box over the rings.
    private func text(_ value: String, x: Int, y: Int, color: Int, size: Int, bg: Int) {
        let clean = String(value.replacingOccurrences(of: "'", with: "").prefix(24))
        go(wire.cmdSetBackground(bg))
        go(wire.cmdText(clean, x: x, y: y, color: color, size: size))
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
                go(wire.cmdFill(left, prev.y, right, prev.y + clearH - 1, prev.bg))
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
        go(wire.cmdFill(x, y, x + maxW, y + size - 1, bg))
        text(shown, x: x, y: y, color: color, size: size, bg: bg)
    }

    private func draw(_ snap: Snapshot) {
        if inks.isEmpty { prepareInks() }
        if glyphs["bar"] == nil {
            go(wire.cmdFill(0, 0, PanelLayout.lastX, PanelLayout.topBarHeight, 8))
            glyphs["bar"] = Glyph(x: 0, y: 0, w: PanelLayout.width, h: PanelLayout.topBarHeight, text: "bar", color: 8, bg: 8, size: 16)
        }
        let hdmi = snap.hdmi ? "HDMI 已接" : "HDMI 未接"
        let hdmiW = width(hdmi, size: 16)
        let hdmiX = PanelLayout.hdmiRight - hdmiW
        let host = prefs.style(for: .host) == .off ? "" : snap.host
        put("host", host, x: PanelLayout.hostX, y: PanelLayout.hostY, maxW: PanelLayout.hostMaxW, color: ink("host", label: false), size: 16, bg: 8)
        let hostW = host.isEmpty ? 0 : width(fit(host, PanelLayout.hostMaxW, 16), size: 16)
        let marqueeX = PanelLayout.hostX + hostW + PanelLayout.marqueeGap
        let marqueeW = hdmiX - marqueeX - PanelLayout.marqueeGap
        marquee(snap.hardwareLine, x: marqueeX, y: PanelLayout.marqueeY, maxW: marqueeW, color: ink(snap.hardwareLine, label: false), size: 12, bg: 8)
        put("hdmi", hdmi, x: hdmiX, y: PanelLayout.hostY, maxW: hdmiW + 4, color: snap.hdmi ? 5 : ink("hdmi", label: true), size: 16, bg: 8)

        let cursor = PanelLayout.textTop
        let cy = PanelLayout.ringCY
        let gauges = gaugeItems(snap)
        let holes = PanelLayout.gaugeHoles(gauges.count)
        for (index, item) in gauges.enumerated() {
            let cx = holes[index]
            // Sheet rows were cropped at ringSlotXs; ICON row must follow the hole, not the metric.
            guard let iconRow = PanelLayout.iconRow(forHoleX: cx) else { continue }
            // Always prefer flashed antialiased ICON rings (pic 7–12). No vector CIRF fallback.
            _ = showRingIcon(key: item.key, row: iconRow, cx: cx, cy: cy, pct: item.pct)
            // Live hub % even if ICON retries later — sheets are arc-only.
            let label = String(format: "%.0f%%", item.pct)
            paintRingPercent(key: item.key, cx: cx, cy: cy, value: label, color: ink(item.key, label: false))
            // Center caption under the ring (Windows: cx - width(title)/2). Do not left-align
            // into a fixed cx-32 slot — short titles like "CPU" then sit left of the hub.
            let title = item.title
            let capX = cx - width(title, size: PanelLayout.captionSize) / 2
            put("cap-\(item.key)", title, x: capX, y: PanelLayout.captionY, maxW: PanelLayout.captionMaxW, color: ink(item.key, label: true), size: PanelLayout.captionSize, bg: 9)
        }

        let rows = textItems(snap)
        let font = PanelLayout.textFont
        let rowH = PanelLayout.textRowH
        let labelLane = PanelLayout.labelLane
        let gap = PanelLayout.textGap
        let columns = PanelLayout.textColumns
        let maxRows = PanelLayout.maxTextRows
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
        var frame = Int((clamped / 100 * Double(PanelLayout.ringFrames - 1)).rounded())
        frame = min(PanelLayout.ringFrames - 1, max(0, frame))
        let cacheKey = "\(key)@\(cx)"
        if rings[cacheKey] == frame { return true }
        let origin = PanelLayout.ringCell / 2
        let index = row * PanelLayout.ringFrames + frame
        let pic = 6 + picture
        if go(wire.cmdIcon(x: cx - origin, y: cy - origin, pic: pic, xs: PanelLayout.ringFrames, ys: PanelLayout.ringIconRows, index: index)) {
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
        let hubR = PanelLayout.hubRadius
        let ty = cy - PanelLayout.hubTextDY
        let tx = cx - width(value, size: 12) / 2
        // bg 8 matches the solid hub disc; color 1 stays readable on every wallpaper.
        let ink = color >= 20 ? color : 1
        let next = Glyph(x: tx, y: ty, w: max(24, width(value, size: 12)), h: 12, text: value, color: ink, bg: 8, size: 12)
        if let prev = glyphs[id], prev.text == value, prev.color == ink, prev.x == next.x, prev.y == next.y {
            return
        }
        go(wire.cmdCircleFill(cx: cx, cy: cy, radius: hubR, color: 8))
        text(value, x: tx, y: ty, color: ink, size: 12, bg: 8)
        glyphs[id] = next
    }

    private func ringDot(_ cx: Int, _ cy: Int, _ radius: Int, _ stroke: Int, _ step: Int, _ color: Int) {
        let mid = Double(radius) - Double(stroke) / 2
        let ang = -Double.pi / 2 + (Double(step) + 0.5) * (2 * Double.pi / Double(Self.ringSteps))
        let x = Int((Double(cx) + mid * cos(ang)).rounded())
        let y = Int((Double(cy) + mid * sin(ang)).rounded())
        go(wire.cmdCircleFill(cx: x, cy: y, radius: 3, color: color))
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
            go(wire.cmdCircleFill(cx: cx, cy: cy, radius: radius, color: 11))
            if inner > 6 { go(wire.cmdCircleFill(cx: cx, cy: cy, radius: inner, color: 8)) }
            if steps > 0 {
                for n in 0..<steps { ringDot(cx, cy, radius, stroke, n, color) }
            }
            if inner > 6 { go(wire.cmdCircleFill(cx: cx, cy: cy, radius: inner, color: 8)) }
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
                go(wire.cmdFill(prev.x, prev.y, prev.x + prev.w, prev.y + prev.h - 1, 8))
            }
            let tx = cx - width(label, size: 12) / 2
            text(label, x: tx, y: cy - PanelLayout.hubTextDY, color: 1, size: 12, bg: 8)
            glyphs[id] = Glyph(x: tx, y: cy - PanelLayout.hubTextDY, w: width(label, size: 12), h: 12, text: label, color: 1, bg: 8, size: 12)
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
