import Foundation
import IOKit.pwr_mgt

@_silgen_name("MacStatusStartVirtualDisplay")
func MacStatusStartVirtualDisplay() -> UInt32

@_silgen_name("MacStatusStopVirtualDisplay")
func MacStatusStopVirtualDisplay()

final class HeadlessController {
    private var assertionIDs: [IOPMAssertionID] = []
    private(set) var displayID: UInt32 = 0
    private(set) var enabled = false
    private(set) var error = ""

    var assertionCount: Int { assertionIDs.count }

    func enable() {
        if !Thread.isMainThread {
            DispatchQueue.main.sync { self.enable() }
            return
        }
        acquire()
        let id = MacStatusStartVirtualDisplay()
        displayID = id
        enabled = id != 0 || !assertionIDs.isEmpty
        error = id == 0 ? "虚拟显示器未创建" : ""
        if id == 0 && assertionIDs.isEmpty { enabled = false }
    }

    func disable() {
        if !Thread.isMainThread {
            DispatchQueue.main.sync { self.disable() }
            return
        }
        MacStatusStopVirtualDisplay()
        displayID = 0
        releaseAssertions()
        enabled = false
        error = ""
    }

    private func acquire() {
        releaseAssertions()
        let names = [
            kIOPMAssertionTypePreventUserIdleSystemSleep,
            kIOPMAssertionTypePreventUserIdleDisplaySleep,
            kIOPMAssertionTypeNoIdleSleep,
            kIOPMAssertPreventUserIdleSystemSleep,
        ]
        for name in names {
            var id: IOPMAssertionID = 0
            let rc = IOPMAssertionCreateWithName(name as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Mac mini 状态副屏" as CFString, &id)
            if rc == kIOReturnSuccess { assertionIDs.append(id) }
        }
    }

    private func releaseAssertions() {
        for id in assertionIDs { IOPMAssertionRelease(id) }
        assertionIDs.removeAll()
    }
}
