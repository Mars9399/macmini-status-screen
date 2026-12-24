import AppKit
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var snap = Snapshot()
    @Published var ports: [String] = []
    @Published var port = ""
    @Published var displayOn = false
    @Published var frames = 0
    @Published var fails = 0
    @Published var displayError = ""
    @Published var headlessOn = false
    @Published var headlessDetail = "未开启"
    @Published var wallpaper: NSImage?
    @Published var prefs = ScreenPrefs.load()
    @Published var showItems = false
    @Published var theme = ScreenTheme.palette[0]
    @Published var lastTouch = ""

    let panel = SerialPanel()
    let headless = HeadlessController()
    private let sampler = Sampler()
    private var timer: Timer?
    private var wallpaperKey = ""
    private var nextTheme = Date()

    func start() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        BLEBattery.shared.start()
        panel.onTouch = { [weak self] touch in
            Task { @MainActor in self?.handlePanelTouch(touch) }
        }
        refreshPorts()
        if port.isEmpty { port = ports.first ?? "" }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        if prefs.dynamicBackground {
            nextTheme = Date().addingTimeInterval(TimeInterval(max(5, prefs.backgroundSeconds)))
        }
        if !port.isEmpty { setDisplay(true) }
    }

    func refreshPorts() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        ports = names.filter { $0.hasPrefix("cu.usbserial") || $0.hasPrefix("cu.usbmodem") }
            .sorted()
            .map { "/dev/\($0)" }
        if !ports.contains(port) { port = ports.first ?? "" }
    }

    func setDisplay(_ on: Bool) {
        displayOn = on
        if on, !port.isEmpty {
            panel.connect(port, picture: prefs.wallpaper)
            panel.push(snap, prefs: prefs, theme: theme)
            syncWallpaper(force: true)
        } else {
            panel.disconnect()
            displayError = ""
            lastTouch = ""
        }
    }

    func setHeadless(_ on: Bool) {
        if on {
            headless.enable()
            headlessOn = headless.enabled
            headlessDetail = headless.error.isEmpty
                ? "显示器 \(headless.displayID) · 断言 \(headless.assertionCount)"
                : headless.error
        } else {
            headless.disable()
            headlessOn = false
            headlessDetail = "未开启"
        }
    }

    private func tick() {
        snap = sampler.sample()
        frames = panel.frames
        fails = panel.fails
        displayError = panel.lastError
        syncWallpaper(force: false)
        if displayOn && !port.isEmpty {
            panel.push(snap, prefs: prefs, theme: theme)
        }
        if prefs.dynamicBackground, Date() >= nextTheme {
            stepWallpaper(1)
        }
    }

    /// GPU36ATP hotzones: BN 1–5 cycle that ring metric; 6 prev wallpaper;
    /// 7/9/0 next wallpaper; 8 toggle wallpaper auto-rotate.
    private func handlePanelTouch(_ touch: PanelTouch) {
        let gaugeCount = Metric.allCases.filter { prefs.style(for: $0) == .gauge }.prefix(ScreenPrefs.gaugeLimit).count
        let bn = touch.hotzone ?? PanelLayout.hotzone(atX: touch.x, y: touch.y, gaugeCount: gaugeCount)
        lastTouch = "触摸 BN\(bn)"
        guard displayOn else { return }
        switch bn {
        case 1...5:
            cycleGauge(slot: bn - 1)
        case 6:
            stepWallpaper(-1)
        case 8:
            setDynamicBackground(!prefs.dynamicBackground)
            lastTouch = prefs.dynamicBackground ? "壁纸轮换开" : "壁纸轮换关"
        default:
            // 7 / 9 / 0 / 32 → next wallpaper, matching Windows handleTouch.
            stepWallpaper(1)
        }
    }

    private func stepWallpaper(_ delta: Int) {
        let ids = WallpaperCatalog.all.map(\.id)
        guard let idx = ids.firstIndex(of: prefs.wallpaper), !ids.isEmpty else { return }
        let next = (idx + delta + ids.count) % ids.count
        setWallpaper(ids[next])
        nextTheme = Date().addingTimeInterval(TimeInterval(max(5, prefs.backgroundSeconds)))
    }

    private func cycleGauge(slot: Int) {
        let shown = Metric.allCases.filter { prefs.style(for: $0) == .gauge }.prefix(ScreenPrefs.gaugeLimit).map { $0 }
        guard slot >= 0, slot < shown.count else { return }
        let current = shown[slot]
        let pool = Metric.allCases.filter(\.canGauge)
        guard let start = pool.firstIndex(of: current) else { return }
        var replacement: Metric?
        for offset in 1...pool.count {
            let candidate = pool[(start + offset) % pool.count]
            if !shown.enumerated().contains(where: { $0.offset != slot && $0.element == candidate }) {
                replacement = candidate
                break
            }
        }
        guard let next = replacement, next != current else { return }
        var updated = prefs
        updated.mode[current] = .text
        updated.mode[next] = .gauge
        prefs = updated
        prefs.save()
        lastTouch = "环槽 \(current.title)→\(next.title)"
        if displayOn && !port.isEmpty {
            panel.push(snap, prefs: prefs, theme: theme)
        }
    }

    func setStyle(_ metric: Metric, _ style: ShowAs) {
        var next = style
        if next == .gauge && !metric.canGauge { next = .text }
        var updated = prefs
        updated.mode[metric] = next
        if next == .gauge {
            var gauges = Metric.allCases.filter { updated.style(for: $0) == .gauge }
            while gauges.count > ScreenPrefs.gaugeLimit {
                guard let drop = gauges.first(where: { $0 != metric }) else { break }
                updated.mode[drop] = .text
                gauges.removeAll { $0 == drop }
            }
        }
        prefs = updated
        prefs.save()
        // Apply layout immediately so rings/text match the new 副屏项目 choice.
        if displayOn && !port.isEmpty {
            panel.push(snap, prefs: prefs, theme: theme)
        }
    }

    func setDynamicBackground(_ on: Bool) {
        prefs.dynamicBackground = on
        prefs.save()
        if on { nextTheme = Date() }
    }

    func setWallpaper(_ id: Int) {
        prefs.wallpaper = id
        prefs.save()
        panel.showPicture(id)
    }

    func setBackgroundSeconds(_ seconds: Int) {
        prefs.backgroundSeconds = seconds
        prefs.save()
        nextTheme = Date().addingTimeInterval(TimeInterval(seconds))
    }

    private func syncWallpaper(force: Bool) {
        guard let url = WallpaperMaker.currentURL() else { return }
        let id = WallpaperMaker.identity(of: url)
        if !force && id == wallpaperKey { return }
        wallpaperKey = id
        DispatchQueue.global(qos: .userInitiated).async {
            let preview = WallpaperMaker.previewImage(url: url)
            DispatchQueue.main.async {
                if let preview { self.wallpaper = preview }
            }
        }
    }

}

@main
struct MacStatusApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            DesktopView()
                .environmentObject(model)
                .frame(width: 760, height: 460)
                .onAppear { model.start() }
        }
        .windowResizability(.contentSize)
    }
}

struct DesktopView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            wallpaper
            VStack(spacing: 0) {
                menuBar
                Spacer(minLength: 0)
                dock
            }
        }
        .frame(width: 760, height: 460)
        .clipped()
    }

    private var wallpaper: some View {
        Group {
            if let image = model.wallpaper {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: [Color(white: 0.15), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: 760, height: 460)
    }

    private var menuBar: some View {
        HStack(spacing: 10) {
            Text(model.snap.host).font(.system(size: 12, weight: .semibold))
            Text(model.snap.model).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Text(model.snap.uptime).font(.system(size: 12)).monospacedDigit()
            Button("显示项") { model.showItems.toggle() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .popover(isPresented: Binding(get: { model.showItems }, set: { model.showItems = $0 }), arrowEdge: .bottom) {
                    DisplayOptions()
                        .environmentObject(model)
                }
            Picker("", selection: $model.port) {
                ForEach(model.ports, id: \.self) { Text($0.replacingOccurrences(of: "/dev/", with: "")).tag($0) }
            }
            .pickerStyle(.menu)
            .frame(width: 150)
            Button(model.displayOn ? "副屏开" : "副屏关") { model.setDisplay(!model.displayOn) }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button(model.headlessOn ? "无HDMI开" : "无HDMI") { model.setHeadless(!model.headlessOn) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .frame(height: 36)
        .background(.ultraThinMaterial)
    }

    private var dock: some View {
        HStack(spacing: 12) {
            mini(model.snap.cpu, "CPU", Color(red: 0.0, green: 0.73, blue: 0.84))
            mini(model.snap.gpu, "GPU", Color(red: 0.58, green: 0.42, blue: 0.96))
            mini(model.snap.memPercent, "内存", Color(red: 0.91, green: 0.58, blue: 0.19))
            mini(model.snap.diskPercent, "硬盘", Color(red: 0.22, green: 0.77, blue: 0.43))
            mini(model.snap.netPercent, "网络", Color(red: 0.20, green: 0.55, blue: 0.95))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.snap.memUsed) / \(model.snap.memTotal)  ·  交换 \(Int(model.snap.swapPercent))%  ·  \(model.snap.pressure)")
                Text(String(format: "↓ %.2f  ↑ %.2f Mbps    读 %.1f  写 %.1f MB/s", model.snap.downMbps, model.snap.upMbps, model.snap.readMBps, model.snap.writeMBps))
                Text(String(format: "负载 %.2f %.2f %.2f    %@ %.0f%%    %@", model.snap.load[0], model.snap.load[1], model.snap.load[2], model.snap.topName, model.snap.topCPU, model.snap.ip))
                    .lineLimit(1)
                Text(model.snap.hdmi ? "HDMI 已接" : "HDMI 未接")
                Text(model.snap.batteries.isEmpty ? "外设 无" : model.snap.batteries.map { "\($0.kind) \($0.name) \($0.label)" }.joined(separator: "  "))
                    .lineLimit(1)
                Text(model.displayError.isEmpty
                     ? (model.displayOn
                        ? "副屏 \(model.frames) 帧 · \(model.headlessDetail)\(model.lastTouch.isEmpty ? "" : " · \(model.lastTouch)")"
                        : "副屏未连接 · \(model.headlessDetail)")
                     : model.displayError)
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
            .shadow(color: .black.opacity(0.55), radius: 1.5, y: 1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.clear)
    }

    private func mini(_ pct: Double, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: min(1, max(0, pct / 100)))
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(pct.rounded()))")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.75), radius: 1.2, y: 0.5)
            }
            .frame(width: 36, height: 36)
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

struct DisplayOptions: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("副屏项目").font(.headline)
                Text("圆环最多 5 个，可切换哪些项目显示为仪表；第 6 个会自动改成文字。改完后副屏立即刷新。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(Metric.allCases) { metric in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(metric.title).font(.caption)
                        Picker(metric.title, selection: Binding(
                            get: { model.prefs.style(for: metric) },
                            set: { model.setStyle(metric, $0) }
                        )) {
                            Text("关").tag(ShowAs.off)
                            if metric.canGauge { Text("仪表").tag(ShowAs.gauge) }
                            Text("文字").tag(ShowAs.text)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
                Divider().padding(.vertical, 4)
                Text("壁纸").font(.headline)
                Text("使用系统自带静态壁纸，写入屏幕后按编号调用。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Picker("壁纸", selection: Binding(
                    get: { model.prefs.wallpaper },
                    set: { model.setWallpaper($0) }
                )) {
                    ForEach(WallpaperCatalog.all) { item in
                        Text(item.name).tag(item.id)
                    }
                }
                .labelsHidden()
                if model.snap.batteries.isEmpty {
                    Text("未发现已连接的蓝牙外设").font(.caption2).foregroundStyle(.secondary)
                } else {
                    ForEach(model.snap.batteries) { battery in
                        Text("\(battery.kind)  \(battery.name)  \(battery.label)").font(.caption)
                    }
                }
            }
            .padding(14)
        }
        .frame(width: 280, height: 420)
    }
}
