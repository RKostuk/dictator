import AppKit
import Carbon.HIToolbox

/// What a system-wide key can do.
enum HotkeyAction: String, CaseIterable, Codable, Identifiable {
    case dictation
    case history
    case pasteLast
    case meeting

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dictation: return tr("Диктування", "Dictation")
        case .history: return tr("Швидка історія", "Quick history")
        case .pasteLast: return tr("Вставити останнє", "Paste last")
        case .meeting: return tr("Мітинг", "Meeting")
        }
    }

    var symbol: String {
        switch self {
        case .dictation: return "keyboard"
        case .history: return "clock"
        case .pasteLast: return "doc.on.clipboard"
        case .meeting: return "person.2"
        }
    }

    var defaultShortcut: Shortcut {
        switch self {
        case .dictation: return .single(.rightCommand)
        case .history: return .single(.rightShift)
        case .pasteLast: return .double(.rightShift)
        case .meeting:
            return Shortcut(
                kind: .combo, keyCode: UInt16(kVK_ANSI_Slash),
                modifiers: ModifierKey.rightCommand.deviceBit, keyLabel: "/")
        }
    }
}

/// A modifier key that can work on its own. Left and right are told apart.
enum ModifierKey: UInt16, CaseIterable {
    case rightCommand = 54
    case leftCommand = 55
    case leftShift = 56
    case leftOption = 58
    case leftControl = 59
    case rightShift = 60
    case rightOption = 61
    case rightControl = 62
    case function = 63

    /// Device-dependent bit (IOKit NX_DEVICE…KEYMASK) set while this very key is held.
    /// The generic ⌘/⇧ flags stay set while the other side's key is down, so they are no use.
    var deviceBit: UInt {
        switch self {
        case .leftControl: return 0x0001
        case .leftShift: return 0x0002
        case .rightShift: return 0x0004
        case .leftCommand: return 0x0008
        case .rightCommand: return 0x0010
        case .leftOption: return 0x0020
        case .rightOption: return 0x0040
        case .rightControl: return 0x2000
        case .function: return NSEvent.ModifierFlags.function.rawValue
        }
    }

    var symbol: String {
        switch self {
        case .leftCommand, .rightCommand: return "⌘"
        case .leftShift, .rightShift: return "⇧"
        case .leftOption, .rightOption: return "⌥"
        case .leftControl, .rightControl: return "⌃"
        case .function: return "fn"
        }
    }

    var isRight: Bool { [.rightCommand, .rightShift, .rightOption, .rightControl].contains(self) }

    /// "Правий ⌘", "Лівий ⌥", "fn".
    var name: String {
        if self == .function { return "fn" }
        return (isRight ? tr("Правий ", "Right ") : tr("Лівий ", "Left ")) + symbol
    }

    /// The same key on the other side of the keyboard.
    var twin: ModifierKey? {
        switch self {
        case .leftCommand: return .rightCommand
        case .rightCommand: return .leftCommand
        case .leftShift: return .rightShift
        case .rightShift: return .leftShift
        case .leftOption: return .rightOption
        case .rightOption: return .leftOption
        case .leftControl: return .rightControl
        case .rightControl: return .leftControl
        case .function: return nil
        }
    }

    /// Order the keys print in: ⌃ ⌥ ⇧ ⌘, as macOS menus do.
    var order: Int {
        switch self {
        case .leftControl, .rightControl: return 0
        case .leftOption, .rightOption: return 1
        case .leftShift, .rightShift: return 2
        case .leftCommand, .rightCommand: return 3
        case .function: return 4
        }
    }

    /// The ⌘ ⌥ ⌃ ⇧ keys a combo can be built from (fn is left out: macOS sets its flag
    /// by itself for arrows and F-keys, so it cannot be matched reliably).
    static let comboKeys: [ModifierKey] = allCases.filter { $0 != .function }
    static let comboMask: UInt = comboKeys.reduce(0) { $0 | $1.deviceBit }
}

/// One system-wide shortcut: a modifier tapped once, tapped twice, or held with a key.
struct Shortcut: Codable, Equatable, Hashable {
    enum Kind: String, Codable { case single, double, combo }

    var kind: Kind
    /// single/double: the modifier's key code. combo: the main key's code.
    var keyCode: UInt16
    /// combo: device bits of the modifiers held. A right-side bit asks for that very key;
    /// a left-side bit accepts either side, the way ⌘K works in every app.
    var modifiers: UInt = 0
    /// combo: how the main key prints, captured when it was recorded.
    var keyLabel: String = ""

    static func single(_ key: ModifierKey) -> Shortcut { Shortcut(kind: .single, keyCode: key.rawValue) }
    static func double(_ key: ModifierKey) -> Shortcut { Shortcut(kind: .double, keyCode: key.rawValue) }

    /// The lone modifier of a single/double shortcut.
    var modifier: ModifierKey? { kind == .combo ? nil : ModifierKey(rawValue: keyCode) }

    var comboModifiers: [ModifierKey] {
        ModifierKey.comboKeys.filter { modifiers & $0.deviceBit != 0 }.sorted { $0.order < $1.order }
    }

    /// Keycaps to draw, in order.
    var caps: [String] {
        switch kind {
        case .single, .double: return [modifier?.name ?? "?"]
        case .combo:
            // Shortcuts saved by older builds spell the space bar in Ukrainian.
            let key = keyLabel == "Space" || keyLabel == "Пробіл" ? tr("Пробіл", "Space") : keyLabel
            return comboModifiers.map { $0.isRight ? $0.name : $0.symbol } + [key]
        }
    }

    /// Plain text for captions: "Правий ⌘ + /", "Правий ⇧ двічі".
    var label: String {
        let text = caps.joined(separator: " + ")
        return kind == .double ? text + tr(" двічі", " twice") : text
    }

    /// Whether a key-down with these flags is this combo.
    func matches(keyCode code: Int64, flags: UInt) -> Bool {
        guard kind == .combo, code == Int64(keyCode) else { return false }
        for key in ModifierKey.comboKeys where !key.isRight {
            guard let right = key.twin else { continue }
            let wantLeft = modifiers & key.deviceBit != 0
            let wantRight = modifiers & right.deviceBit != 0
            let hasLeft = flags & key.deviceBit != 0
            let hasRight = flags & right.deviceBit != 0
            if wantRight {
                // That very key, and the left one only if it was asked for too.
                guard hasRight, wantLeft || !hasLeft else { return false }
            } else if wantLeft {
                guard hasLeft || hasRight else { return false }
            } else {
                guard !hasLeft, !hasRight else { return false }
            }
        }
        return true
    }

    /// How a key prints on a keycap.
    static func label(forKeyCode code: UInt16, characters: String?) -> String {
        switch Int(code) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default:
            let text = (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return text.isEmpty ? "#\(code)" : text
        }
    }
}

extension Dictionary where Key == HotkeyAction, Value == Shortcut {
    /// Why `shortcut` cannot go to `action`, or nil when it can.
    func conflict(_ shortcut: Shortcut, for action: HotkeyAction) -> String? {
        if action == .dictation && shortcut.kind == .double {
            return tr("Для диктування — одна клавіша або комбінація", "Dictation needs a single key or a combo")
        }
        for (other, existing) in self where other != action {
            if existing == shortcut { return tr("Уже зайнято: «\(other.title)»", "Already used by “\(other.title)”") }
            // Dictation reacts the moment its key goes down, so the same key cannot also
            // be tapped for something else.
            let dictationKey = other == .dictation ? existing : (action == .dictation ? shortcut : nil)
            let otherKey = other == .dictation ? shortcut : existing
            if let dictationKey, dictationKey.kind == .single, otherKey.kind != .combo,
                dictationKey.keyCode == otherKey.keyCode
            {
                return tr("Ця клавіша вже запускає диктування", "This key already starts dictation")
            }
        }
        return nil
    }
}
