import AppKit
import SwiftUI

/// A borderless, transparent panel that floats above every app and every Space
/// without taking focus away from the app the person is typing in.
final class FloatingPanel: NSPanel {
    private let acceptsKey: Bool

    init<Content: View>(size: NSSize, acceptsKey: Bool, @ViewBuilder content: () -> Content) {
        self.acceptsKey = acceptsKey
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        becomesKeyOnlyIfNeeded = !acceptsKey
        let host = NSHostingView(rootView: content())
        host.frame = NSRect(origin: .zero, size: size)
        contentView = host
    }

    required init?(coder: NSCoder) {
        fatalError("FloatingPanel is created in code only")
    }

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    /// Places the panel horizontally centred on the screen with the mouse.
    func place(bottomOffset: CGFloat? = nil, topFraction: CGFloat? = nil) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var origin = NSPoint(x: visible.midX - frame.width / 2, y: visible.minY + 80)
        if let bottomOffset {
            origin.y = visible.minY + bottomOffset
        } else if let topFraction {
            origin.y = visible.maxY - visible.height * topFraction - frame.height
        }
        setFrameOrigin(origin)
    }
}

/// Bottom-of-screen capsule shown while dictating into another app.
@MainActor
final class HUDController {
    /// Room for the 520-pt live-text bubble (three lines) above the capsule.
    nonisolated static let size = NSSize(width: 580, height: 200)

    private lazy var panel = FloatingPanel(size: Self.size, acceptsKey: false) {
        DictationHUDView().environmentObject(AppState.shared)
    }

    func show() {
        panel.place(bottomOffset: 40)
        // Fade in rather than pop up.
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        let panel = panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: {
            // A new recording may have started while fading out.
            MainActor.assumeIsolated {
                if panel.alphaValue == 0 { panel.orderOut(nil) }
            }
        }
    }
}

/// Spotlight-style history picker opened with the right ⇧ key.
@MainActor
final class QuickPickerController {
    let model = QuickPickerModel()
    private var monitor: Any?
    private lazy var panel = FloatingPanel(size: NSSize(width: 700, height: 580), acceptsKey: true) {
        QuickPickerView().environmentObject(self.model).environmentObject(AppState.shared)
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show() {
        model.reset()
        model.onChoose = { [weak self] transcript in self?.choose(transcript) }
        model.onClose = { [weak self] in self?.hide() }
        panel.place(topFraction: 0.16)
        DiagnosticLog.write("picker show frontmost=\(DiagnosticLog.frontmost)")
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
    }

    func hide() {
        panel.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func choose(_ transcript: Transcript) {
        DiagnosticLog.write("picker choose frontmost=\(DiagnosticLog.frontmost) panelKey=\(panel.isKeyWindow)")
        hide()
        // Opened over Слово's own window: ⌘V would land in Слово, which has no text field.
        if NSWorkspace.shared.frontmostApplication == NSRunningApplication.current {
            Paster.copy(transcript.text)
            AppState.shared.showToast("Скопійовано · ⌘V, щоб вставити")
            return
        }
        // The panel never activated our app, so the previous app still has the cursor.
        // "Do nothing" is about fresh dictation; choosing a history item still delivers it.
        let action = AppState.shared.afterAction
        Paster.deliver(transcript.text, action: action == .nothing ? .pasteAndCopy : action)
    }

    private func installKeyMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = event.keyCode
            let command = event.modifierFlags.contains(.command)
            let consumed = MainActor.assumeIsolated { () -> Bool in
                self?.model.handleKey(code, command: command) ?? false
            }
            return consumed ? nil : event
        }
    }
}

@MainActor
final class QuickPickerModel: ObservableObject {
    @Published var query = ""
    @Published var selection = 0
    @Published var copiedID: UUID?

    var onChoose: ((Transcript) -> Void)?
    var onClose: (() -> Void)?

    var results: [Transcript] {
        let all = AppState.shared.history
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = q.isEmpty ? all : all.filter { $0.text.lowercased().contains(q) }
        return Array(filtered.prefix(8))
    }

    func reset() {
        query = ""
        selection = 0
        copiedID = nil
    }

    func choose(at index: Int) {
        let list = results
        guard list.indices.contains(index) else { return }
        onChoose?(list[index])
    }

    /// Returns true when the key was handled and should not reach the text field.
    func handleKey(_ code: UInt16, command: Bool) -> Bool {
        let count = results.count
        switch code {
        case 125:  // ↓
            if count > 0 { selection = min(selection + 1, count - 1) }
            return true
        case 126:  // ↑
            selection = max(selection - 1, 0)
            return true
        case 36, 76:  // ↩ / enter
            choose(at: selection)
            return true
        case 53:  // esc
            onClose?()
            return true
        case 8 where command:  // ⌘C
            let list = results
            if list.indices.contains(selection) {
                Paster.copy(list[selection].text)
                copiedID = list[selection].id
            }
            return true
        default:
            return false
        }
    }
}
