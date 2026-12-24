import Foundation

enum Metric: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, disk, net
    case swap, battery
    case host, model, uptime
    case pressure, diskIO, load, ip, top, cores

    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "内存"
        case .disk: return "硬盘"
        case .net: return "网络"
        case .swap: return "交换"
        case .battery: return "外设电池"
        case .host: return "主机名"
        case .model: return "型号"
        case .uptime: return "运行时间"
        case .pressure: return "内存压力"
        case .diskIO: return "磁盘读写"
        case .load: return "负载"
        case .ip: return "地址"
        case .top: return "最高进程"
        case .cores: return "核数"
        }
    }
    var canGauge: Bool {
        switch self {
        case .cpu, .gpu, .memory, .disk, .net, .swap, .battery: return true
        default: return false
        }
    }
}

enum ShowAs: String, Codable, CaseIterable {
    case off, gauge, text
    var title: String {
        switch self {
        case .off: return "关"
        case .gauge: return "仪表"
        case .text: return "文字"
        }
    }
}

struct RGB: Equatable {
    var r: Int
    var g: Int
    var b: Int
}

struct WallpaperChoice: Identifiable {
    var id: Int
    var name: String
}

enum WallpaperCatalog {
    static let all: [WallpaperChoice] = [
        WallpaperChoice(id: 1, name: "索诺玛地平线"),
        WallpaperChoice(id: 2, name: "索诺玛"),
        WallpaperChoice(id: 3, name: "蓝色"),
        WallpaperChoice(id: 4, name: "紫色"),
        WallpaperChoice(id: 5, name: "橙色"),
        WallpaperChoice(id: 6, name: "默认航拍"),
    ]
}

struct ScreenTheme: Equatable {
    var name: String
    var bg: RGB
    var panel: RGB

    static let palette: [ScreenTheme] = [
        ScreenTheme(name: "墨蓝", bg: RGB(r: 16, g: 28, b: 38), panel: RGB(r: 28, g: 46, b: 60)),
        ScreenTheme(name: "松绿", bg: RGB(r: 16, g: 34, b: 28), panel: RGB(r: 28, g: 52, b: 42)),
        ScreenTheme(name: "暮紫", bg: RGB(r: 32, g: 22, b: 40), panel: RGB(r: 52, g: 36, b: 64)),
        ScreenTheme(name: "暖褐", bg: RGB(r: 36, g: 26, b: 18), panel: RGB(r: 58, g: 42, b: 28)),
        ScreenTheme(name: "石板", bg: RGB(r: 28, g: 30, b: 34), panel: RGB(r: 46, g: 50, b: 56)),
        ScreenTheme(name: "深青", bg: RGB(r: 12, g: 36, b: 38), panel: RGB(r: 22, g: 58, b: 60)),
    ]

    static func random(except current: ScreenTheme?) -> ScreenTheme {
        let pool = palette.filter { $0.name != current?.name }
        return pool.randomElement() ?? palette[0]
    }
}

struct ScreenPrefs: Equatable {
    var mode: [Metric: ShowAs] = [
        .cpu: .gauge, .gpu: .gauge, .memory: .gauge, .disk: .gauge, .net: .gauge,
        .swap: .text, .battery: .text, .host: .text, .uptime: .text,
        .load: .text, .ip: .text, .pressure: .text,
        .model: .off, .diskIO: .off, .top: .text, .cores: .off,
    ]
    static let gaugeLimit = 5
    var wallpaper = 1
    var dynamicBackground = false
    var backgroundSeconds = 60

    func style(for metric: Metric) -> ShowAs {
        let value = mode[metric] ?? .off
        if value == .gauge && !metric.canGauge { return .text }
        return value
    }

    static let storageKey = "screenPrefs.v3"

    static func load() -> ScreenPrefs {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let raw = try? JSONDecoder().decode(Stored.self, from: data) else { return ScreenPrefs() }
        var prefs = ScreenPrefs()
        prefs.wallpaper = raw.wallpaper
        prefs.dynamicBackground = raw.dynamicBackground
        prefs.backgroundSeconds = raw.backgroundSeconds
        for (key, value) in raw.mode {
            if let metric = Metric(rawValue: key), let style = ShowAs(rawValue: value) {
                prefs.mode[metric] = style
            }
        }
        return prefs
    }

    func save() {
        let raw = Stored(
            mode: Dictionary(uniqueKeysWithValues: mode.map { ($0.key.rawValue, $0.value.rawValue) }),
            wallpaper: wallpaper,
            dynamicBackground: dynamicBackground,
            backgroundSeconds: backgroundSeconds
        )
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private struct Stored: Codable {
        var mode: [String: String]
        var wallpaper: Int = 1
        var dynamicBackground: Bool
        var backgroundSeconds: Int
    }
}
