import Foundation

struct Snapshot {
    var host = "—"
    var model = ""
    var uptime = "—"
    var coresCount = 0
    var cpu = 0.0
    var gpu = 0.0
    var cores: [Double] = []
    var load = [0.0, 0.0, 0.0]
    var memPercent = 0.0
    var memUsed = "—"
    var memTotal = "—"
    var swapPercent = 0.0
    var pressure = "—"
    var diskPercent = 0.0
    var diskUsed = "—"
    var diskFree = "—"
    var readMBps = 0.0
    var writeMBps = 0.0
    var downMbps = 0.0
    var upMbps = 0.0
    var netPercent = 0.0
    var ip = "—"
    var topName = "—"
    var topCPU = 0.0
    var procCount = 0
    var batteries: [PeripheralBattery] = []
    var hdmi = false
    var hardwareLine = ""
}

struct PeripheralBattery: Equatable, Identifiable {
    var name: String
    var percent: Int?
    var kind: String
    var id: String { name }
    var label: String {
        if let percent { return "\(percent)%" }
        return "在线"
    }
}

func formatBytes(_ n: Double) -> String {
    var value = n
    let units = ["B", "KB", "MB", "GB", "TB"]
    var index = 0
    while abs(value) >= 1024, index < units.count - 1 {
        value /= 1024
        index += 1
    }
    if index == 0 { return "\(Int(value)) \(units[index])" }
    return String(format: "%.1f %@", value, units[index])
}

func formatUptime(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds))
    let days = s / 86400
    let hours = (s % 86400) / 3600
    let mins = (s % 3600) / 60
    if days > 0 { return String(format: "%d天 %02d:%02d", days, hours, mins) }
    return String(format: "%02d:%02d", hours, mins)
}
