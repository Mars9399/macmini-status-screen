import CoreGraphics
import Darwin
import Foundation

final class Sampler {
    private var lastCPU: [(UInt32, UInt32, UInt32, UInt32)] = []
    private var lastNetIn: UInt64 = 0
    private var lastNetOut: UInt64 = 0
    private var lastRead: UInt64 = 0
    private var lastWrite: UInt64 = 0
    private var lastTime = Date()
    private var lastProcs: [Int32: UInt64] = [:]
    private var primed = false
    /// First host_processor_info read only primes counters; never treat it as load.
    private var cpuPrimed = false
    private var smoothCPU = 0.0
    private var smoothGPU = 0.0
    private var smoothMem = 0.0
    private var smoothDisk = 0.0
    private var smoothNet = 0.0
    private var smoothSwap = 0.0
    private var smoothCPUReady = false
    private var smoothOtherReady = false
    private let batteryLock = NSLock()
    private var batteryCache: [PeripheralBattery] = []
    private var batteryFetched = Date.distantPast
    private var batteryLoading = false

    /// Light EMA — lower alpha keeps ring arcs from chattering across fine frames.
    private static let smoothAlpha = 0.38

    func sample() -> Snapshot {
        let now = Date()
        let dt = max(0.2, now.timeIntervalSince(lastTime))
        var snap = Snapshot()
        snap.host = hostName()
        snap.model = sysctlString("hw.model") ?? ""
        snap.uptime = formatUptime(now.timeIntervalSince(bootDate() ?? now))
        snap.coresCount = Int(sysctlInt("hw.ncpu") ?? 0)

        let ticks = cpuTicks()
        var rawCPU: Double?
        if cpuPrimed, !lastCPU.isEmpty, ticks.count == lastCPU.count {
            var values: [Double] = []
            for i in 0..<ticks.count {
                let du = delta(ticks[i].0, lastCPU[i].0)
                let ds = delta(ticks[i].1, lastCPU[i].1)
                let di = delta(ticks[i].2, lastCPU[i].2)
                let dn = delta(ticks[i].3, lastCPU[i].3)
                let total = du + ds + di + dn
                let busy = total > 0 ? Double(du + ds + dn) / Double(total) * 100 : 0
                values.append(busy)
            }
            snap.cores = values.map { ($0 * 10).rounded() / 10 }
            rawCPU = values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }
        lastCPU = ticks
        cpuPrimed = true

        fillMemory(&snap)
        fillDisk(&snap)
        let rawGPU = gpuUtilization()
        fillNetwork(&snap, dt: dt)
        fillDiskIO(&snap, dt: dt)
        fillLoad(&snap)
        fillProcs(&snap, dt: dt)
        snap.pressure = pressureName()
        snap.ip = primaryIPv4() ?? "—"
        snap.batteries = peripheralBatteries()
        snap.hdmi = hdmiConnected()

        // Gauge percents: smooth after the first *interval* CPU sample so a
        // lifetime/prime tick (~idle floor near 12% on some hosts) never seeds EMA.
        let rawMem = snap.memPercent
        let rawDisk = snap.diskPercent
        let rawNet = snap.netPercent
        let rawSwap = snap.swapPercent
        if !smoothOtherReady {
            smoothGPU = rawGPU
            smoothMem = rawMem
            smoothDisk = rawDisk
            smoothNet = rawNet
            smoothSwap = rawSwap
            smoothOtherReady = true
        } else {
            let a = Self.smoothAlpha
            smoothGPU = smoothGPU * (1 - a) + rawGPU * a
            smoothMem = smoothMem * (1 - a) + rawMem * a
            smoothDisk = smoothDisk * (1 - a) + rawDisk * a
            smoothNet = smoothNet * (1 - a) + rawNet * a
            smoothSwap = smoothSwap * (1 - a) + rawSwap * a
        }
        if let rawCPU {
            if !smoothCPUReady {
                smoothCPU = rawCPU
                smoothCPUReady = true
            } else {
                let a = Self.smoothAlpha
                smoothCPU = smoothCPU * (1 - a) + rawCPU * a
            }
            snap.cpu = min(100, max(0, smoothCPU))
        } else {
            snap.cpu = 0
        }
        snap.gpu = min(100, max(0, smoothGPU))
        snap.memPercent = min(100, max(0, smoothMem))
        snap.diskPercent = min(100, max(0, smoothDisk))
        snap.netPercent = min(100, max(0, smoothNet))
        snap.swapPercent = min(100, max(0, smoothSwap))

        let chip = sysctlString("machdep.cpu.brand_string") ?? snap.model
        snap.hardwareLine = [chip, "\(snap.coresCount)核", snap.memTotal, "磁盘 \(snap.diskUsed)"]
            .filter { !$0.isEmpty }
            .joined(separator: "   ·   ")

        lastTime = now
        primed = true
        return snap
    }

    private func delta(_ now: UInt32, _ prev: UInt32) -> UInt64 {
        now >= prev ? UInt64(now - prev) : UInt64(now)
    }

    private func hostName() -> String {
        if let name = Host.current().localizedName, !name.isEmpty { return name }
        return sysctlString("kern.hostname") ?? "Mac"
    }

    private func sysctlString(_ name: String) -> String? {
        var size = 0
        if sysctlbyname(name, nil, &size, nil, 0) != 0 || size <= 0 { return nil }
        var buf = [CChar](repeating: 0, count: size)
        if sysctlbyname(name, &buf, &size, nil, 0) != 0 { return nil }
        return String(cString: buf)
    }

    private func sysctlInt(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname(name, &value, &size, nil, 0) != 0 { return nil }
        return value
    }

    private func bootDate() -> Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &tv, &size, nil, 0) != 0 { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec))
    }

    private func cpuTicks() -> [(UInt32, UInt32, UInt32, UInt32)] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount)
        guard kr == KERN_SUCCESS, let info else { return [] }
        defer {
            let bytes = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), bytes)
        }
        let cpus = Int(count)
        return info.withMemoryRebound(to: processor_cpu_load_info.self, capacity: cpus) { ptr in
            (0..<cpus).map { i in
                let t = ptr[i].cpu_ticks
                return (t.0, t.1, t.2, t.3)
            }
        }
    }

    private func fillMemory(_ snap: inout Snapshot) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let pages = UInt64(sysctlInt("hw.pagesize").map(UInt32.init) ?? UInt32(vm_kernel_page_size))
        let total = UInt64(bitPattern: Int64(sysctlU64("hw.memsize") ?? 0))
        if kr == KERN_SUCCESS, total > 0 {
            let usedPages = UInt64(stats.internal_page_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
            let used = usedPages * pages
            snap.memPercent = min(100, Double(used) / Double(total) * 100)
            snap.memUsed = formatBytes(Double(used))
            snap.memTotal = formatBytes(Double(total))
        }
        if let swap = swapUsage(), swap.xsu_total > 0 {
            snap.swapPercent = Double(swap.xsu_used) / Double(swap.xsu_total) * 100
        }
    }

    private func sysctlU64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        if sysctlbyname(name, &value, &size, nil, 0) != 0 { return nil }
        return value
    }

    private func swapUsage() -> xsw_usage? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &usage, &size, nil, 0) != 0 { return nil }
        return usage
    }

    private func fillDisk(_ snap: inout Snapshot) {
        var fs = statfs()
        if statfs("/", &fs) != 0 { return }
        let bsize = UInt64(fs.f_bsize)
        let blocks = UInt64(fs.f_blocks)
        let bfree = UInt64(fs.f_bfree)
        let bavail = UInt64(fs.f_bavail)
        let used = (blocks > bfree ? blocks - bfree : 0) * bsize
        let avail = bavail * bsize
        let denom = used + avail
        snap.diskPercent = denom > 0 ? Double(used) / Double(denom) * 100 : 0
        snap.diskUsed = formatBytes(Double(used))
        snap.diskFree = formatBytes(Double(avail))
    }

    private func fillNetwork(_ snap: inout Snapshot, dt: TimeInterval) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return }
        defer { freeifaddrs(ifaddr) }
        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        var linkBps: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            let name = String(cString: ifa.pointee.ifa_name)
            let up = (ifa.pointee.ifa_flags & UInt32(IFF_UP)) != 0
            if name != "lo0", up, let data = ifa.pointee.ifa_data {
                let stats = data.assumingMemoryBound(to: if_data.self)
                bytesIn += UInt64(stats.pointee.ifi_ibytes)
                bytesOut += UInt64(stats.pointee.ifi_obytes)
                let baud = UInt64(stats.pointee.ifi_baudrate)
                if baud > linkBps { linkBps = baud }
            }
            cursor = ifa.pointee.ifa_next
        }
        if primed {
            let down = bytesIn >= lastNetIn ? bytesIn - lastNetIn : 0
            let up = bytesOut >= lastNetOut ? bytesOut - lastNetOut : 0
            snap.downMbps = Double(down) * 8 / dt / 1_000_000
            snap.upMbps = Double(up) * 8 / dt / 1_000_000
            let linkMbps = linkBps >= 1_000_000 ? Double(linkBps) / 1_000_000 : 1000
            snap.netPercent = min(100, (snap.downMbps + snap.upMbps) / linkMbps * 100)
        }
        lastNetIn = bytesIn
        lastNetOut = bytesOut
    }

    private func gpuUtilization() -> Double {
        var best = 0.0
        for name in ["AGXAccelerator", "IOAccelerator"] {
            best = max(best, acceleratorUtilization(name))
        }
        return min(100, max(0, best))
    }

    private func acceleratorUtilization(_ name: String) -> Double {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else {
            return 0
        }
        defer { IOObjectRelease(iterator) }
        var best = 0.0
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let raw = props?.takeRetainedValue() as? [String: Any] else { continue }
            best = max(best, utilization(in: raw))
        }
        return best
    }

    private func utilization(in raw: [String: Any]) -> Double {
        let stats = raw["PerformanceStatistics"] as? [String: Any] ?? raw
        let keys = ["Device Utilization %", "Renderer Utilization %", "Tiler Utilization %", "GPU Activity(%)"]
        var best = 0.0
        for key in keys {
            if let value = (stats[key] as? NSNumber)?.doubleValue {
                best = max(best, value)
            }
        }
        return best
    }

    private func fillDiskIO(_ snap: inout Snapshot, dt: TimeInterval) {
        let io = diskBytes()
        if primed {
            let read = io.read >= lastRead ? io.read - lastRead : 0
            let write = io.write >= lastWrite ? io.write - lastWrite : 0
            snap.readMBps = Double(read) / dt / 1_000_000
            snap.writeMBps = Double(write) / dt / 1_000_000
        }
        lastRead = io.read
        lastWrite = io.write
    }

    private func diskBytes() -> (read: UInt64, write: UInt64) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iter) }
        var read: UInt64 = 0
        var write: UInt64 = 0
        while case let service = IOIteratorNext(iter), service != 0 {
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let raw = props?.takeRetainedValue() as? [String: Any],
                  let stats = raw["Statistics"] as? [String: Any] else { continue }
            if let n = stats["Bytes (Read)"] as? NSNumber { read += n.uint64Value }
            if let n = stats["Bytes (Write)"] as? NSNumber { write += n.uint64Value }
        }
        return (read, write)
    }

    private func fillLoad(_ snap: inout Snapshot) {
        var load = [Double](repeating: 0, count: 3)
        if getloadavg(&load, 3) == 3 {
            snap.load = load.map { ($0 * 100).rounded() / 100 }
        }
    }

    private func pressureName() -> String {
        var level: UInt32 = 0
        var size = MemoryLayout<UInt32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) != 0 {
            return "—"
        }
        switch level {
        case 1: return "正常"
        case 2: return "警告"
        case 4: return "临界"
        default: return "—"
        }
    }

    private func primaryIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var found: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            if name == "lo0" { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if name == "en0" { return ip }
                if found == nil { found = ip }
            }
        }
        return found
    }

    private func fillProcs(_ snap: inout Snapshot, dt: TimeInterval) {
        let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        let count = Int(bytes) / MemoryLayout<pid_t>.size
        guard count > 0 else { return }
        var pids = [pid_t](repeating: 0, count: count)
        let used = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, bytes)
        let n = Int(used) / MemoryLayout<pid_t>.size
        var current: [Int32: UInt64] = [:]
        var names: [Int32: String] = [:]
        var bestName = "—"
        var bestCPU = 0.0
        var alive = 0
        for pid in pids.prefix(n) where pid > 0 {
            var info = proc_taskinfo()
            let got = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size))
            if got <= 0 { continue }
            alive += 1
            let ticks = info.pti_total_user + info.pti_total_system
            current[pid] = ticks
            if primed, let prev = lastProcs[pid], ticks >= prev, dt > 0 {
                let cpu = Double(ticks - prev) / 1_000_000_000 / dt * 100
                if cpu > bestCPU {
                    bestCPU = cpu
                    var buf = [CChar](repeating: 0, count: 256)
                    proc_name(pid, &buf, UInt32(buf.count))
                    names[pid] = String(cString: buf)
                    bestName = names[pid] ?? "—"
                }
            }
        }
        lastProcs = current
        snap.procCount = alive
        snap.topName = bestName
        snap.topCPU = (bestCPU * 10).rounded() / 10
    }

    /// Bluetooth battery lives in the system Bluetooth report, not IOHID BatteryPercent.
    private func peripheralBatteries() -> [PeripheralBattery] {
        batteryLock.lock()
        let cached = batteryCache
        let stale = Date().timeIntervalSince(batteryFetched) >= 8 && !batteryLoading
        if stale { batteryLoading = true }
        batteryLock.unlock()
        if stale {
            DispatchQueue.global(qos: .utility).async {
                let parsed = self.loadBluetoothReport()
                self.batteryLock.lock()
                self.batteryCache = parsed
                self.batteryFetched = Date()
                self.batteryLoading = false
                self.batteryLock.unlock()
            }
        }
        return cached
    }

    private func loadBluetoothReport() -> [PeripheralBattery] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPBluetoothDataType", "-json"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [] }
        task.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        var parsed = Self.parseBluetoothJSON(data)
        for (name, percent) in BLEBattery.shared.levels {
            if let index = parsed.firstIndex(where: { $0.name == name || name.contains($0.name) || $0.name.contains(name) }) {
                parsed[index].percent = percent
            } else {
                parsed.append(PeripheralBattery(name: name, percent: percent, kind: "外设"))
            }
        }
        return parsed
    }

    private static func parseBluetoothJSON(_ data: Data) -> [PeripheralBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groups = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var found: [PeripheralBattery] = []
        for group in groups {
            for item in group["device_connected"] as? [[String: Any]] ?? [] {
                for (name, raw) in item {
                    guard let info = raw as? [String: Any] else { continue }
                    let kind = kindName(info["device_minorType"] as? String)
                    let percent = percentValue(info["device_batteryLevelMain"] as? String)
                    found.append(PeripheralBattery(name: name, percent: percent, kind: kind))
                }
            }
        }
        return found
    }

    private static func kindName(_ value: String?) -> String {
        switch value {
        case "Keyboard": return "键盘"
        case "Mouse": return "鼠标"
        case "Trackpad": return "触控板"
        case "Headphones": return "耳机"
        default: return "外设"
        }
    }

    private static func percentValue(_ text: String?) -> Int? {
        guard let text else { return nil }
        let digits = text.filter(\.isNumber)
        return Int(digits)
    }

    private static func parseBluetooth(_ text: String) -> [PeripheralBattery] {
        var found: [PeripheralBattery] = []
        var inConnected = false
        var name = ""
        var percent: Int?
        var kind = "外设"
        func flush() {
            let title = name.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return }
            found.append(PeripheralBattery(name: title, percent: percent, kind: kind))
            name = ""
            percent = nil
            kind = "外设"
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "Connected:" { inConnected = true; continue }
            if line == "Not Connected:" || line == "Bluetooth Controller:" {
                if inConnected { flush() }
                inConnected = false
                continue
            }
            guard inConnected else { continue }
            if line.hasSuffix(":") {
                let key = String(line.dropLast())
                let fields = ["Address", "Vendor ID", "Product ID", "Battery Level", "Firmware Version", "Minor Type", "Services", "RSSI", "Case Version", "Serial Number", "Serial Number (Left)", "Serial Number (Right)"]
                if !fields.contains(key) {
                    flush()
                    name = key
                    continue
                }
            }
            if line.hasPrefix("Battery Level:") {
                let digits = line.filter(\.isNumber)
                percent = Int(digits)
            } else if line.hasPrefix("Minor Type:") {
                let value = line.replacingOccurrences(of: "Minor Type:", with: "").trimmingCharacters(in: .whitespaces)
                switch value {
                case "Keyboard": kind = "键盘"
                case "Mouse": kind = "鼠标"
                case "Trackpad": kind = "触控板"
                case "Headphones": kind = "耳机"
                default: kind = "外设"
                }
            }
        }
        if inConnected { flush() }
        return found
    }

    private func hdmiConnected() -> Bool {
        var count: UInt32 = 0
        if CGGetActiveDisplayList(0, nil, &count) != .success || count == 0 { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        if CGGetActiveDisplayList(count, &ids, &count) != .success { return false }
        for id in ids.prefix(Int(count)) where CGDisplayIsBuiltin(id) == 0 {
            if CGDisplayVendorNumber(id) == 0xEEEE { continue }
            return true
        }
        return false
    }
}
