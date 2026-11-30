import AppKit
import SwiftUI

@main
struct DictatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // The App body must not observe AppState: every @Published change (audio levels,
    // timer, permissions) would rebuild all scenes, and with MenuBarExtra(isInserted:)
    // that feeds back into SwiftUI's scene update and recurses until the stack overflows.
    // Views observe the state themselves; the scene only tracks the menu-bar toggle,
    // which AppState persists under the same UserDefaults key.
    private var state: AppState { AppState.shared }
    @AppStorage("showInMenuBar") private var showInMenuBar = true

    var body: some Scene {
        Window("Слово", id: "main") {
            RootView()
                .environmentObject(state)
                .frame(minWidth: 860, minHeight: 560)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 620)

        // Settings live in their own window, as on the rest of macOS (⌘,).
        Window(tr("Налаштування", "Settings"), id: "settings") {
            SettingsWindowView()
                .environmentObject(state)
                .frame(minWidth: 560, minHeight: 480)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 600, height: 680)

        MenuBarExtra(isInserted: $showInMenuBar) {
            MenuBarMenuView()
                .environmentObject(state)
                .preferredColorScheme(.dark)
        } label: {
            MenuBarIcon(state: state)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarIcon: View {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: state.phase.isLive ? "record.circle.fill" : "waveform.circle")
            .onAppear {
                let open = openWindow
                state.windowOpener = { open(id: "main") }
                state.settingsOpener = { open(id: "settings") }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// macOS restores the last window frame over `defaultSize`, so a size from an earlier
    /// layout would come back forever. Forget it once when the default changes.
    func applicationWillFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        let key = "windowSize900Applied"
        guard !defaults.bool(forKey: key) else { return }
        defaults.removeObject(forKey: "NSWindow Frame main")
        defaults.set(true, forKey: key)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppState.shared.start()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// No Dock icon (LSUIElement): opening the app again from Finder or Spotlight
    /// brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { AppState.shared.openMainWindow() }
        return true
    }
}
