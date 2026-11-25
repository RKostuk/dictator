import AppKit

/// Watches the right ⌘ and right ⇧ keys on their own, system-wide.
///
/// A key counts only when pressed alone: if any other key or modifier is used while it is
/// held (⌘C, ⇧A …), the press is treated as a normal shortcut and ignored.
/// System-wide monitoring needs the Accessibility permission.
final class HotkeyMonitor {
    /// Right ⌘ went down.
    var onDictationDown: (() -> Void)?
    /// Right ⌘ went up. `solo` is false when another key was used meanwhile.
    var onDictationUp: ((_ solo: Bool, _ heldFor: TimeInterval) -> Void)?
    /// Another key was used while right ⌘ was held.
    var onDictationCombo: (() -> Void)?
    /// Right ⇧ was tapped on its own.
    var onHistoryTap: (() -> Void)?
    /// Right ⌘ + / — the meeting shortcut. Called on the main queue.
    var onMeetingShortcut: (() -> Void)?

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?

    private var monitors: [Any] = []
    private var rightCommandDown = false
    private var rightShiftDown = false
    private var commandCombo = false
    private var shiftCombo = false
    private var commandDownAt = Date()
    private var shiftDownAt = Date()

    private enum KeyCode {
        static let rightCommand: UInt16 = 54
        static let rightShift: UInt16 = 60
        /// The "/" key position (ANSI); the same physical key whatever the layout.
        static let slash: Int64 = 44
    }

    /// Device-dependent modifier bits (IOKit's NX_DEVICERCMDKEYMASK / NX_DEVICERSHIFTKEYMASK).
    /// The generic .command / .shift flags stay set while the left key is held, which made a
    /// release of the right key go unnoticed and left the hotkey stuck.
    private enum DeviceFlag {
        static let rightCommand: UInt = 0x10
        static let rightShift: UInt = 0x04
    }

    func start() {
        stop()
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in
            self?.handleFlags(e)
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] _ in
            self?.handleKeyDown()
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] e in
            self?.handleFlags(e)
            return e
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            self?.handleKeyDown()
            return e
        }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        tap = nil
        tapSource = nil
    }

    /// Installs the keyboard tap for right ⌘ + /. A global NSEvent monitor can only watch,
    /// so the "/" would still reach the front app (in editors that comments out a line);
    /// the tap swallows it. Needs Accessibility; safe to call again once it is granted.
    func startShortcutTap() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, refcon in
                    guard let refcon else { return Unmanaged.passUnretained(event) }
                    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                    return monitor.handleTap(type: type, event: event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            DiagnosticLog.write("shortcut tap unavailable (no Accessibility yet)")
            return
        }
        tap = port
        tapSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func handleTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown,
            event.getIntegerValueField(.keyboardEventKeycode) == KeyCode.slash,
            event.flags.rawValue & UInt64(DeviceFlag.rightCommand) != 0
        else { return Unmanaged.passUnretained(event) }
        // Mark the right ⌘ press as a shortcut so releasing it does not toggle dictation.
        markCombo()
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            DispatchQueue.main.async { [weak self] in self?.onMeetingShortcut?() }
        }
        return nil
    }

    private func handleFlags(_ event: NSEvent) {
        switch event.keyCode {
        case KeyCode.rightCommand:
            let down = event.modifierFlags.rawValue & DeviceFlag.rightCommand != 0
            if down && !rightCommandDown {
                rightCommandDown = true
                commandCombo = false
                commandDownAt = Date()
                onDictationDown?()
            } else if !down && rightCommandDown {
                rightCommandDown = false
                onDictationUp?(!commandCombo, Date().timeIntervalSince(commandDownAt))
            }
        case KeyCode.rightShift:
            let down = event.modifierFlags.rawValue & DeviceFlag.rightShift != 0
            if down && !rightShiftDown {
                rightShiftDown = true
                shiftCombo = false
                shiftDownAt = Date()
            } else if !down && rightShiftDown {
                rightShiftDown = false
                if !shiftCombo && Date().timeIntervalSince(shiftDownAt) < 0.6 {
                    onHistoryTap?()
                }
            }
        default:
            // Some other modifier changed while ours is held: it is a shortcut, not our key.
            markCombo()
        }
    }

    private func handleKeyDown() {
        markCombo()
    }

    private func markCombo() {
        if rightCommandDown && !commandCombo {
            commandCombo = true
            onDictationCombo?()
        }
        if rightShiftDown { shiftCombo = true }
    }
}
