import AppKit

/// Watches the app's shortcuts system-wide: modifier keys tapped on their own (right ⌘,
/// right ⇧ …), tapped twice, or held with another key (right ⌘ + /).
///
/// A lone modifier counts only when pressed alone: if any other key or modifier is used
/// while it is held (⌘C, ⇧A …), the press is a normal shortcut and is ignored.
/// System-wide monitoring needs the Accessibility permission.
final class HotkeyMonitor {
    /// The dictation key went down.
    var onDictationDown: (() -> Void)?
    /// The dictation key went up. `solo` is false when another key was used meanwhile.
    var onDictationUp: ((_ solo: Bool, _ heldFor: TimeInterval) -> Void)?
    /// Another key was used while the dictation key was held.
    var onDictationCombo: (() -> Void)?
    /// Any other shortcut fired. Called on the main queue.
    var onAction: ((HotkeyAction) -> Void)?

    var shortcuts: [HotkeyAction: Shortcut] = [:] {
        didSet { pending = nil }
    }
    /// While a shortcut is being recorded in settings, nothing fires and nothing is swallowed.
    var suspended = false {
        didSet {
            pending = nil
            held.removeAll()
        }
    }

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var monitors: [Any] = []

    private struct Press {
        var at: Date
        var combo = false
    }
    /// Lone modifiers held right now.
    private var held: [ModifierKey: Press] = [:]

    /// A tap that may still become a double tap.
    private struct PendingTap {
        var key: ModifierKey
        var task: DispatchWorkItem
        var secondDown = false
    }
    private var pending: PendingTap? {
        willSet { pending?.task.cancel() }
    }
    /// How long after a tap a second one still counts as a double.
    private let doubleWindow: TimeInterval = 0.3

    /// Combo keys whose key-down was swallowed, so their key-up is swallowed too.
    private var swallowed: Set<Int64> = []
    /// When the dictation shortcut is a combo: when its key went down.
    private var comboDictationAt: Date?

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

    /// Installs the keyboard tap for combos (right ⌘ + / …). A global NSEvent monitor can
    /// only watch, so the key would still reach the front app (in editors "/" comments out
    /// a line); the tap swallows it. Needs Accessibility; safe to call again once granted.
    func startShortcutTap() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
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

    // MARK: Combos

    private func handleTap(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp {
            guard swallowed.remove(code) != nil else { return Unmanaged.passUnretained(event) }
            if shortcuts[.dictation]?.kind == .combo, shortcuts[.dictation]?.keyCode == UInt16(code),
                let at = comboDictationAt
            {
                comboDictationAt = nil
                let heldFor = Date().timeIntervalSince(at)
                DispatchQueue.main.async { [weak self] in self?.onDictationUp?(true, heldFor) }
            }
            return nil
        }
        guard type == .keyDown, !suspended else { return Unmanaged.passUnretained(event) }
        let flags = UInt(event.flags.rawValue)
        guard let action = HotkeyAction.allCases.first(where: { shortcuts[$0]?.matches(keyCode: code, flags: flags) == true })
        else { return Unmanaged.passUnretained(event) }

        // The modifiers held for this combo must not count as lone taps when released.
        markCombo()
        swallowed.insert(code)
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
        if action == .dictation {
            comboDictationAt = Date()
            DispatchQueue.main.async { [weak self] in self?.onDictationDown?() }
        } else {
            DispatchQueue.main.async { [weak self] in self?.onAction?(action) }
        }
        return nil
    }

    // MARK: Lone modifiers

    private func handleFlags(_ event: NSEvent) {
        guard !suspended else { return }
        guard let key = ModifierKey(rawValue: event.keyCode) else {
            markCombo()
            return
        }
        // A release the monitor never saw (secure input, a system dialog, a sleep) leaves
        // a key "held" forever, and every later tap then counts as part of a shortcut.
        // The flags say what is really down: forget whatever they no longer show.
        let flags = event.modifierFlags.rawValue
        for (stale, _) in held where stale != key && flags & stale.deviceBit == 0 {
            held.removeValue(forKey: stale)
            DiagnosticLog.write("hotkey cleared stuck \(stale)")
        }
        let down = flags & key.deviceBit != 0
        if down && held[key] == nil {
            // Pressed while another modifier is held: part of a shortcut, for both of them.
            let together = !held.isEmpty
            markCombo()
            held[key] = Press(at: Date(), combo: together)
            keyWentDown(key)
        } else if !down, let press = held.removeValue(forKey: key) {
            keyWentUp(key, solo: !press.combo, heldFor: Date().timeIntervalSince(press.at))
        }
    }

    private func keyWentDown(_ key: ModifierKey) {
        if shortcuts[.dictation] == .single(key) { onDictationDown?() }
        guard let tap = pending else { return }
        if tap.key != key {
            firePending()
        } else if !tap.secondDown {
            // The second tap has begun: stop the timer, its release decides.
            pending = PendingTap(key: key, task: DispatchWorkItem {}, secondDown: true)
        }
    }

    private func keyWentUp(_ key: ModifierKey, solo: Bool, heldFor: TimeInterval) {
        if shortcuts[.dictation] == .single(key) {
            onDictationUp?(solo, heldFor)
            return
        }
        let tapped = solo && heldFor < 0.6
        let single = action(for: .single(key))
        let double = action(for: .double(key))

        if let tap = pending, tap.key == key, tap.secondDown {
            pending = nil
            if tapped, let double {
                onAction?(double)
            } else if let single {
                // The second press was a shortcut of its own: the first was a plain tap.
                onAction?(single)
            }
            return
        }
        guard tapped else {
            if single != nil || double != nil {
                DiagnosticLog.write("hotkey \(key) not a tap solo=\(solo) held=\(String(format: "%.2f", heldFor))s")
            }
            return
        }
        guard double != nil else {
            if let single { onAction?(single) }
            return
        }
        // Wait a moment: a second tap makes it the double.
        let task = DispatchWorkItem { [weak self] in self?.firePending() }
        pending = PendingTap(key: key, task: task)
        DispatchQueue.main.asyncAfter(deadline: .now() + doubleWindow, execute: task)
    }

    /// The first tap stood alone after all.
    private func firePending() {
        guard let tap = pending else { return }
        pending = nil
        guard !tap.secondDown, let single = action(for: .single(tap.key)) else { return }
        onAction?(single)
    }

    private func action(for shortcut: Shortcut) -> HotkeyAction? {
        HotkeyAction.allCases.first { $0 != .dictation && shortcuts[$0] == shortcut }
    }

    private func handleKeyDown() {
        guard !suspended else { return }
        markCombo()
        // Typing between two taps: the first one was a plain tap.
        if let tap = pending, !tap.secondDown { firePending() }
    }

    private func markCombo() {
        for key in held.keys where held[key]?.combo == false {
            held[key]?.combo = true
            if shortcuts[.dictation] == .single(key) { onDictationCombo?() }
        }
    }
}
