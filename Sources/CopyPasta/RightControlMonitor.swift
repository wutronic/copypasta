import AppKit
import Carbon
import IOKit.hidsystem

extension Shortcut {
    static let rightControl = Shortcut(keyCode: UInt32(kVK_RightControl), modifiers: 0, key: "Right Control")

    var isRightControl: Bool { keyCode == Self.rightControl.keyCode && modifiers == 0 }

    static func rightControlState(for event: NSEvent) -> Bool? {
        guard event.type == .flagsChanged, UInt32(event.keyCode) == rightControl.keyCode else { return nil }
        // The generic .control flag stays set if left Control is still held.
        return event.modifierFlags.rawValue & UInt(NX_DEVICERCTLKEYMASK) != 0
    }
}

/// Carbon hotkeys need a primary key. A modifier pressed on its own sends flagsChanged instead.
final class RightControlMonitor {
    private let down: () -> Void
    private let up: () -> Void
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var accessTimer: Timer?
    private var isPressed = false

    init(down: @escaping () -> Void, up: @escaping () -> Void) {
        self.down = down
        self.up = up
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
            return event
        }
        refreshAccess()
        // A user can grant or revoke access in Settings while the popover is closed.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshAccess() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        accessTimer = timer
    }

    private func refreshAccess() {
        if Accessibility.isTrusted {
            guard globalMonitor == nil else { return }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                self?.handle(event)
            }
        } else if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
            releaseIfPressed()
        }
    }

    private func handle(_ event: NSEvent) {
        guard let pressed = Shortcut.rightControlState(for: event), pressed != isPressed else { return }
        isPressed = pressed
        if pressed { down() } else { up() }
    }

    func stop() {
        accessTimer?.invalidate()
        accessTimer = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        releaseIfPressed()
    }

    private func releaseIfPressed() {
        if isPressed {
            isPressed = false
            up()
        }
    }
}
