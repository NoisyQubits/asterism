import AppKit
import SwiftUI

@main
struct BankVaultApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: VaultStore

    /// The one vault store, shared by the main window and the menu bar panel.
    @MainActor static var sharedStore: VaultStore?

    init() {
        VaultSettings.registerDefaults()
        var store: VaultStore?
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demo") { store = VaultStore.demo() }
        #endif
        let s = store ?? VaultStore()
        BankVaultApp.sharedStore = s
        _store = StateObject(wrappedValue: s)
    }

    var body: some Scene {
        Window("Asterism", id: "main") {
            RootView()
                .environmentObject(store)
                .modifier(ZoomRoot())
                .frame(minWidth: 960, minHeight: 600)
        }
        .windowResizability(.contentMinSize)
        // Always open the window at launch, and never restore window state (even after a crash/force-quit).
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {}
            ZoomCommands()
            CommandMenu("Vault") {
                Button("Lock Vault") { store.lock() }
                    .keyboardShortcut("l", modifiers: [.command, .control])
                    .disabled(store.state != .unlocked)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            ZoomKeyMonitor.install()
            if let store = BankVaultApp.sharedStore {
                QuickAccessController.shared.install(store: store)
            }
        }
    }

    /// With the menu bar icon on, closing the window keeps the app (and quick access) running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated { !QuickAccessController.shared.menuBarEnabled }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { ClipboardGuard.shared.clearIfOwned() }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: VaultStore
    @AppStorage(SettingsKey.hideFromCapture) private var hideFromCapture = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            switch store.state {
            case .needsSetup: SetupView()
            case .locked: LockView()
            case .unlocked: MainView()
            }
        }
        .background(WindowConfigurator(hideFromCapture: hideFromCapture && !store.isDemo))
        .onAppear { WindowOpener.openMain = { openWindow(id: "main") } }
        .alert("Asterism", isPresented: Binding(get: { store.errorMessage != nil },
                                                   set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

/// Excludes the window from screen capture where macOS honours it, and disables state restoration.
struct WindowConfigurator: NSViewRepresentable {
    var hideFromCapture: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { apply(to: view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { apply(to: nsView.window) }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        window.sharingType = hideFromCapture ? .none : .readOnly
        window.isRestorable = false
    }
}
