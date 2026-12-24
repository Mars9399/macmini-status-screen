import Darwin
import Foundation

/// Serial dialect for the 400×240 panel.
/// Protocol note `internal/36aptp-protocol.md`: GPU36ATP / 36aptp keeps the
/// UsartGPU statement set (`STDM;` … `OK`) at 115200 8N1. Native SHMICTRL CMD
/// is only relevant before the panel is converted to UsartGPU II.
enum PanelDialect: String {
    case usartGpu
    case shmi36aptp
}

enum PanelAckPolicy {
    /// Wait until the panel replies with ASCII "OK" (UsartGPU / GPU36ATP).
    case waitOK
    /// Native SHMICTRL CMD: after CR LF, delay at least this many milliseconds.
    case delayMs(Int)
}

/// Isolated serial I/O, command builders, ACK, and touch-frame parsing.
final class PanelWire {
    /// GPU36ATP uses the UsartGPU statement machine.
    var dialect: PanelDialect = .usartGpu
    private(set) var fd: Int32 = -1
    private var rx = Data()
    private var pendingTouches: [PanelTouch] = []
    private(set) var fails = 0
    var lastError = ""

    var isOpen: Bool { fd >= 0 }

    var ackPolicy: PanelAckPolicy {
        switch dialect {
        case .usartGpu:
            return .waitOK
        case .shmi36aptp:
            return .delayMs(100)
        }
    }

    func resetFails() { fails = 0 }

    func open(_ path: String) -> Bool {
        close()
        let opened = openPort(path)
        fd = opened
        rx.removeAll()
        pendingTouches.removeAll()
        return opened >= 0
    }

    func close() {
        if fd >= 0 { Darwin.close(fd) }
        fd = -1
        rx.removeAll()
        pendingTouches.removeAll()
    }

    @discardableResult
    func go(_ cmd: String) -> Bool {
        send(cmd, countFail: true)
    }

    /// Touch setup on a non-touch panel may return error/timeout; drawing continues.
    @discardableResult
    func goOptional(_ cmd: String) -> Bool {
        send(cmd, countFail: false, wait: 0.28)
    }

    /// Pull unsolicited bytes (touch / echo) without sending a command.
    func pollTouches() -> [PanelTouch] {
        guard fd >= 0 else { return [] }
        readAvailable()
        harvestTouches()
        let out = pendingTouches
        pendingTouches.removeAll()
        return out
    }

    // MARK: - Command builders

    func cmdEnterHostDraw() -> String { "STDM;" }
    func cmdDirection0() -> String { dialect == .shmi36aptp ? "direction(0);" : "DR0;" }

    func cmdSetColor(_ index: Int, _ rgb565: Int) -> String {
        dialect == .shmi36aptp ? "scc(\(index),\(rgb565));" : "SCC(\(index),\(rgb565));"
    }

    func cmdSetBackground(_ index: Int) -> String {
        dialect == .shmi36aptp ? "sbc(\(index));" : "SBC(\(index));"
    }

    func cmdClear(_ color: Int) -> String {
        dialect == .shmi36aptp ? "cls(\(color));" : "CLS(\(color));"
    }

    func cmdFill(_ x1: Int, _ y1: Int, _ x2: Int, _ y2: Int, _ color: Int) -> String {
        dialect == .shmi36aptp
            ? "boxf(\(x1),\(y1),\(x2),\(y2),\(color));"
            : "BOXF(\(x1),\(y1),\(x2),\(y2),\(color));"
    }

    func cmdText(_ value: String, x: Int, y: Int, color: Int, size: Int) -> String {
        if dialect == .shmi36aptp {
            let dot = size <= 12 ? 12 : 16
            return "ds(\(dot),\(x),\(y),'\(value)',\(color));"
        }
        let op = size <= 12 ? "DS12" : "DS16"
        return "\(op)(\(x),\(y),'\(value)',\(color));"
    }

    func cmdLayerText(_ value: String, x: Int, y: Int, color: Int, size: Int) -> String {
        if dialect == .shmi36aptp {
            return cmdText(value, x: x, y: y, color: color, size: size)
        }
        let op = size <= 12 ? "PS12" : "PS16"
        return "\(op)(1,\(x),\(y),'\(value)',\(color),0,0);"
    }

    func cmdBackgroundPic(_ picture: Int) -> String {
        dialect == .shmi36aptp ? "bpic(\(picture));" : "BPIC(1,0,0,\(picture));"
    }

    func cmdPic(_ picture: Int) -> String {
        dialect == .shmi36aptp ? "pic(0,0,\(picture));" : "PIC(0,0,\(picture));"
    }

    func cmdCropPic(x: Int, y: Int, picture: Int, w: Int, h: Int) -> String {
        dialect == .shmi36aptp
            ? "cpic(\(x),\(y),\(picture),\(x),\(y),\(w),\(h));"
            : "CPIC(\(x),\(y),\(picture),\(x),\(y),\(w),\(h));"
    }

    func cmdIcon(x: Int, y: Int, pic: Int, xs: Int, ys: Int, index: Int) -> String {
        dialect == .shmi36aptp
            ? "icon(\(x),\(y),\(pic),\(xs),\(ys),\(index));"
            : "ICON(\(x),\(y),\(pic),\(xs),\(ys),\(index));"
    }

    func cmdCircleFill(cx: Int, cy: Int, radius: Int, color: Int) -> String {
        dialect == .shmi36aptp
            ? "circlefill(\(cx),\(cy),\(radius),\(color));"
            : "CIRF(\(cx),\(cy),\(radius),\(color));"
    }

    /// GPU36ATP: disable touch before rewriting hidden hotzones.
    func cmdTouchOff() -> String { "TPN(0);" }
    /// Hidden hotzone. `n` is 1…31; lift reports `[BN:n]`.
    func cmdHotzone(_ n: Int, x1: Int, y1: Int, x2: Int, y2: Int) -> String {
        "BTN(\(n),\(x1),\(y1),\(x2),\(y2),0);"
    }
    /// Hotzone mode; lift returns `[BN:n]`.
    func cmdTouchHotzoneMode() -> String { "TPN(2);" }
    /// Coordinate mode fallback; lift returns `[TP:x,y]`.
    func cmdTouchCoordMode() -> String { "TPN(1);" }

    // MARK: - Private

    private func send(_ cmd: String, countFail: Bool, wait: TimeInterval = 0.6) -> Bool {
        guard fd >= 0 else { return false }
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        var data = cmd.data(using: enc) ?? Data(cmd.utf8)
        data.append(contentsOf: [0x0d, 0x0a])
        data.withUnsafeBytes { buf in
            if let base = buf.baseAddress { _ = Darwin.write(fd, base, buf.count) }
        }
        let ok = waitAck(timeout: wait)
        if !ok && countFail { fails += 1 }
        return ok
    }

    private func waitAck(timeout: TimeInterval) -> Bool {
        switch ackPolicy {
        case .waitOK:
            return readOK(timeout: timeout)
        case .delayMs(let ms):
            usleep(useconds_t(max(1, ms) * 1000))
            readAvailable()
            harvestTouches()
            return true
        }
    }

    /// Wait for `OK`, but first peel `[BN:]` / `[TP:]` frames out of the same buffer.
    /// Panel `error` (non-touch TPN/BTN) fails the command without clearing touch bytes.
    private func readOK(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            readAvailable()
            harvestTouches()
            if consumeOK() { return true }
            if consumeError() { return false }
            usleep(4000)
        }
        return false
    }

    private func consumeError() -> Bool {
        guard let text = String(data: rx, encoding: .ascii) ?? String(data: rx, encoding: .isoLatin1) else {
            return false
        }
        guard text.lowercased().contains("error") else { return false }
        rx.removeAll()
        return true
    }

    private func consumeOK() -> Bool {
        guard let range = rx.range(of: Data("OK".utf8)) else { return false }
        rx.removeSubrange(range)
        return true
    }

    private func readAvailable() {
        guard fd >= 0 else { return }
        while true {
            var tmp = [UInt8](repeating: 0, count: 256)
            let n = Darwin.read(fd, &tmp, tmp.count)
            if n > 0 {
                rx.append(contentsOf: tmp.prefix(n))
            } else {
                break
            }
        }
    }

    private func harvestTouches() {
        pendingTouches.append(contentsOf: extractTouches())
        if rx.count > 512 {
            rx.removeFirst(rx.count - 256)
        }
    }

    /// Bare ASCII mixed with `OK`: `[BN:n]` in hotzone mode, `[TP:x,y]` in coord mode.
    private func extractTouches() -> [PanelTouch] {
        guard let text = String(data: rx, encoding: .ascii) ?? String(data: rx, encoding: .isoLatin1) else {
            return []
        }
        var touches: [PanelTouch] = []
        var consumed = 0
        let bn = try? NSRegularExpression(pattern: #"\[BN:(\d+)\]"#, options: [.caseInsensitive])
        let tp = try? NSRegularExpression(pattern: #"\[TP:(\d+),(\d+)\]"#, options: [.caseInsensitive])
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var hits: [(range: NSRange, touch: PanelTouch)] = []
        if let bn {
            for match in bn.matches(in: text, range: full) where match.numberOfRanges == 2 {
                let n = Int(ns.substring(with: match.range(at: 1))) ?? 0
                hits.append((match.range, PanelTouch(x: 0, y: 0, kind: .tap, hotzone: n)))
            }
        }
        if let tp {
            for match in tp.matches(in: text, range: full) where match.numberOfRanges == 3 {
                let x = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let y = Int(ns.substring(with: match.range(at: 2))) ?? 0
                hits.append((
                    match.range,
                    PanelTouch(
                        x: PanelLayout.clamp(x, min: 0, max: PanelLayout.lastX),
                        y: PanelLayout.clamp(y, min: 0, max: PanelLayout.lastY),
                        kind: .tap
                    )
                ))
            }
        }
        hits.sort { $0.range.location < $1.range.location }
        for hit in hits {
            touches.append(hit.touch)
            consumed = max(consumed, hit.range.location + hit.range.length)
        }
        if consumed > 0, consumed <= rx.count {
            rx.removeFirst(consumed)
        }
        return touches
    }

    private func openPort(_ path: String) -> Int32 {
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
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
        _ = ioctl(fd, 0x80045402, &speed)
        var bits: UInt32 = 0
        _ = ioctl(fd, 0x4004746A, &bits)
        bits &= ~UInt32(0x2 | 0x4)
        _ = ioctl(fd, 0x8004746D, &bits)
        return fd
    }
}
