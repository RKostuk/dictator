import AppKit
import ApplicationServices
import Carbon.HIToolbox
import OSLog

/// Delivers finished text: copy, paste at the cursor, or both.
enum Paster {
    private static let log = Logger(subsystem: "app.dictator.slovo", category: "paste")

    /// Delivers `text`. Returns false when pasting was wanted but macOS does not let this
    /// app send keystrokes (no Accessibility permission); the text is then only copied.
    @discardableResult
    static func deliver(_ text: String, action: AfterAction) -> Bool {
        let board = NSPasteboard.general
        DiagnosticLog.write("deliver action=\(action.rawValue) chars=\(text.count) axTrusted=\(AXIsProcessTrusted()) frontmost=\(DiagnosticLog.frontmost) appActive=\(NSApp.isActive) keyWindow=\(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "nil") bundle=\(Bundle.main.bundlePath)")
        if action.pastes && !AXIsProcessTrusted() {
            log.error("Paste skipped: Accessibility permission is missing for this build")
            copy(text)
            return false
        }
        switch action {
        case .nothing:
            break
        case .copyOnly:
            copy(text)
        case .pasteAndCopy:
            copy(text)
            pasteSoon()
        case .pasteOnly:
            let saved = snapshot(board)
            copy(text)
            pasteSoon()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                restore(saved, to: board)
            }
        }
        log.info("Delivered \(text.count) characters with action \(action.rawValue, privacy: .public)")
        return true
    }

    static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// Sends ⌘V to the frontmost app. Needs the Accessibility permission.
    static func pasteSoon(after delay: TimeInterval = 0.06) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            DiagnosticLog.write("post ⌘V frontmost=\(DiagnosticLog.frontmost) appActive=\(NSApp.isActive) keyWindow=\(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "nil")")
            let source = CGEventSource(stateID: .combinedSessionState)
            let key = CGKeyCode(kVK_ANSI_V)
            let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)
            down?.flags = .maskCommand
            let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }

    private static func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    private static func restore(_ items: [NSPasteboardItem], to board: NSPasteboard) {
        board.clearContents()
        if !items.isEmpty {
            board.writeObjects(items)
        }
    }
}
