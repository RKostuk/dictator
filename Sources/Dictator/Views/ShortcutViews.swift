import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A shortcut drawn as keycaps: [Правий ⌘] + [/], [Правий ⇧] двічі.
struct ShortcutView: View {
    var shortcut: Shortcut

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(shortcut.caps.enumerated()), id: \.offset) { index, cap in
                if index > 0 {
                    Text("+")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                }
                KeyCapView(label: cap)
            }
            if shortcut.kind == .double {
                Text(tr("двічі", "twice"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
            }
        }
    }
}

/// The keycaps of an action's current shortcut; click to record a new one.
struct ShortcutRecorder: View {
    @EnvironmentObject var state: AppState
    let action: HotkeyAction
    @StateObject private var listener = ShortcutListener()
    @State private var recording = false
    @State private var problem: String?

    var body: some View {
        HStack(spacing: 8) {
            if let problem {
                Text(problem)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.coralText)
                    .transition(.opacity)
            }
            if !recording && state.shortcut(action) != action.defaultShortcut {
                Button {
                    state.resetShortcut(action)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Повернути \(action.defaultShortcut.label)", "Reset to \(action.defaultShortcut.label)"))
            }
            Button {
                recording ? stop() : start()
            } label: {
                Group {
                    if recording {
                        Text(listener.hint)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.coralText)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Theme.coral.opacity(0.12)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Theme.coral.opacity(0.6), lineWidth: 1))
                    } else {
                        ShortcutView(shortcut: state.shortcut(action))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(recording ? tr("Esc — скасувати", "Esc to cancel") : tr("Натисніть, щоб змінити", "Click to change"))
        }
        .animation(.easeOut(duration: 0.15), value: recording)
        .animation(.easeOut(duration: 0.15), value: problem)
        .onDisappear { stop() }
    }

    private func start() {
        problem = nil
        recording = true
        state.suspendShortcuts(true)
        listener.allowDouble = action != .dictation
        listener.onResult = { shortcut in
            stop()
            guard let shortcut else { return }
            if let reason = state.setShortcut(shortcut, for: action) { show(reason) }
        }
        listener.start()
    }

    private func stop() {
        guard recording else { return }
        recording = false
        listener.stop()
        state.suspendShortcuts(false)
    }

    private func show(_ reason: String) {
        problem = reason
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if problem == reason { problem = nil }
        }
    }
}

/// Listens to the keyboard while a shortcut is being recorded. A modifier pressed and let
/// go alone becomes a single tap (or a double, when tapped again quickly); a key pressed
/// with ⌘, ⌥ or ⌃ held becomes a combo. Esc cancels.
@MainActor
final class ShortcutListener: ObservableObject {
    static var idleHint: String { tr("Натисніть клавішу…", "Press a key…") }

    @Published var hint = ShortcutListener.idleHint
    /// nil when recording was cancelled.
    var onResult: ((Shortcut?) -> Void)?
    var allowDouble = true

    private var monitors: [Any] = []
    private var held: [ModifierKey] = []
    /// The one modifier this press began with; nil once anything else joined in.
    private var lone: ModifierKey?
    private var lastTap: (key: ModifierKey, at: Date)?
    private var wait: DispatchWorkItem?

    func start() {
        stop()
        hint = Self.idleHint
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.flags(event) }
            return event
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.key(event) }
            return nil
        }) { monitors.append(m) }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        wait?.cancel()
        wait = nil
        held.removeAll()
        lone = nil
        lastTap = nil
    }

    private func finish(_ shortcut: Shortcut?) {
        let done = onResult
        stop()
        done?(shortcut)
    }

    private func flags(_ event: NSEvent) {
        guard let key = ModifierKey(rawValue: event.keyCode) else { return }
        let down = event.modifierFlags.rawValue & key.deviceBit != 0
        if down {
            guard !held.contains(key) else { return }
            if let tap = lastTap, tap.key != key {
                // Another key after a tap: the tap was the whole shortcut.
                finish(.single(tap.key))
                return
            }
            wait?.cancel()
            lone = held.isEmpty ? key : nil
            held.append(key)
            hint = held.sorted { $0.order < $1.order }.map(\.name).joined(separator: " + ") + " + …"
            return
        }
        held.removeAll { $0 == key }
        guard held.isEmpty else { return }
        guard lone == key else {
            hint = Self.idleHint
            return
        }
        lone = nil
        if let tap = lastTap, tap.key == key, Date().timeIntervalSince(tap.at) < 0.5 {
            finish(.double(key))
            return
        }
        guard allowDouble else {
            finish(.single(key))
            return
        }
        lastTap = (key, Date())
        hint = tr("\(key.name) · ще раз — двічі", "\(key.name) · again for twice")
        let task = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.finish(.single(key)) }
        }
        wait = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
    }

    private func key(_ event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) && held.isEmpty {
            finish(nil)
            return
        }
        guard !event.isARepeat else { return }
        let mods = event.modifierFlags.rawValue & ModifierKey.comboMask
        let shiftOnly = ModifierKey.leftShift.deviceBit | ModifierKey.rightShift.deviceBit
        guard mods & ~shiftOnly != 0 else {
            lone = nil
            hint = tr("Додайте ⌘, ⌥ або ⌃", "Add ⌘, ⌥ or ⌃")
            return
        }
        finish(
            Shortcut(
                kind: .combo, keyCode: event.keyCode, modifiers: mods,
                keyLabel: Shortcut.label(forKeyCode: event.keyCode, characters: event.charactersIgnoringModifiers)))
    }
}
