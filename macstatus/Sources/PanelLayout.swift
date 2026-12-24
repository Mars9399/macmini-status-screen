import Foundation

/// Pixel layout for SHMICTRL-36AP-TP / 36aptp (400×240 landscape).
/// Rings, captions, top bar, and text dock are all derived from these constants.
enum PanelLayout {
    static let width = 400
    static let height = 240
    static let lastX = width - 1
    static let lastY = height - 1

    static let topBarHeight = 34
    static let hostX = 8
    static let hostY = 8
    static let hostMaxW = 150
    static let hdmiRight = 390
    static let marqueeY = 10
    static let marqueeGap = 12

    static let ringCY = 88
    static let ringRadius = 32
    static let ringCell = 68
    /// 9 frames × 5 rows → 612×340 sheets. Hub % is live via paintRingPercent.
    static let ringFrames = 9
    static let ringIconRows = 5
    /// Fixed hole X positions; ICON row must match the flashed sheet crop.
    static let ringSlotXs = [52, 126, 200, 274, 348]
    static let captionSize = 12
    static let captionMaxW = 48
    static var captionY: Int { ringCY + ringRadius + 4 }

    static let textTop = 168
    static let textBottom = 236
    static let textRowH = 22
    static let textFont = 16
    static let labelLane = 64
    static let textGap = 8
    static let textColumns: [(x: Int, w: Int)] = [(8, 188), (208, 184)]
    static var maxTextRows: Int { max(0, (textBottom - textTop) / textRowH) }

    static let hubRadius = 18
    static let hubTextDY = 6

    static func gaugeHoles(_ count: Int) -> [Int] {
        let all = ringSlotXs
        switch min(max(count, 1), all.count) {
        case 1: return [all[2]]
        case 2: return [all[1], all[3]]
        case 3: return [all[0], all[2], all[4]]
        case 4: return [all[0], all[1], all[3], all[4]]
        default: return all
        }
    }

    static func iconRow(forHoleX cx: Int) -> Int? {
        ringSlotXs.firstIndex(of: cx)
    }

    /// Ring slot whose 68×68 ICON cell contains (x, y), if any.
    static func ringSlot(atX x: Int, y: Int) -> Int? {
        let half = ringCell / 2
        guard abs(y - ringCY) <= half else { return nil }
        return ringSlotXs.enumerated().first(where: { abs(x - $0.element) <= half })?.offset
    }

    static func inTopBar(y: Int) -> Bool {
        y >= 0 && y < topBarHeight
    }

    /// Hidden BTN hotzones for GPU36ATP / 36aptp. Width and height stay < 255.
    static let ringHotHalfW = 36
    static let ringHotTop = 52
    static let ringHotBottom = 140

    static func ringHotRect(slot: Int) -> (x1: Int, y1: Int, x2: Int, y2: Int)? {
        guard slot >= 0, slot < ringSlotXs.count else { return nil }
        let cx = ringSlotXs[slot]
        return (
            clamp(cx - ringHotHalfW, min: 0, max: lastX),
            ringHotTop,
            clamp(cx + ringHotHalfW, min: 0, max: lastX),
            ringHotBottom
        )
    }

    static let topLeftHot = (x1: 0, y1: 0, x2: 199, y2: 35)
    static let topRightHot = (x1: 200, y1: 0, x2: 399, y2: 35)
    static let dockLeftHot = (x1: 6, y1: 156, x2: 199, y2: 235)
    static let dockRightHot = (x1: 200, y1: 156, x2: 393, y2: 235)

    /// Map a coordinate-mode tap onto the same BN numbers as hotzone mode.
    static func hotzone(atX x: Int, y: Int, activeSlots: [Int]) -> Int {
        for slot in activeSlots {
            if let rect = ringHotRect(slot: slot),
               x >= rect.x1, x <= rect.x2, y >= rect.y1, y <= rect.y2 {
                return slot + 1
            }
        }
        if hit(x, y, topLeftHot) { return 6 }
        if hit(x, y, topRightHot) { return 7 }
        if hit(x, y, dockLeftHot) { return 8 }
        if hit(x, y, dockRightHot) { return 9 }
        return 0
    }

    private static func hit(_ x: Int, _ y: Int, _ rect: (x1: Int, y1: Int, x2: Int, y2: Int)) -> Bool {
        x >= rect.x1 && x <= rect.x2 && y >= rect.y1 && y <= rect.y2
    }

    static func clamp(_ value: Int, min lo: Int, max hi: Int) -> Int {
        min(hi, max(lo, value))
    }
}

enum PanelTouchKind: String {
    case down, up, move, tap
}

struct PanelTouch: Equatable {
    var x: Int
    var y: Int
    var kind: PanelTouchKind
    /// GPU36ATP hotzone id from `[BN:n]`. `nil` when the frame was `[TP:x,y]`.
    var hotzone: Int? = nil
}
