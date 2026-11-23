import AppKit
import Foundation

// MARK: - Settings (non-secret preferences only)

enum SettingsKey {
    static let uiScale = "uiScale"
    static let autoLockSeconds = "autoLockSeconds"
    static let clipboardClearSeconds = "clipboardClearSeconds"
    static let stepUpHighRisk = "stepUpHighRisk"
    static let stepUpAll = "stepUpAll"
    static let hideFromCapture = "hideFromCapture"
    static let lastBackupAt = "lastBackupAt"
    static let trackUsage = "trackUsage"
    static let menuBarIcon = "menuBarIcon"
    static let quickAccessHotKey = "quickAccessHotKey"
    static let accent = "themeAccent"
    static let appearance = "themeAppearance"
}

enum VaultSettings {
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            SettingsKey.autoLockSeconds: 120,
            SettingsKey.clipboardClearSeconds: 20,
            SettingsKey.stepUpHighRisk: true,
            SettingsKey.stepUpAll: false,
            SettingsKey.hideFromCapture: true,
            SettingsKey.menuBarIcon: true,
            SettingsKey.quickAccessHotKey: true,
            SettingsKey.trackUsage: true,
            // Don't let macOS reopen windows with restored state.
            "NSQuitAlwaysKeepsWindows": false,
        ])
    }

    static var autoLockSeconds: Int { max(15, UserDefaults.standard.integer(forKey: SettingsKey.autoLockSeconds)) }
    static var clipboardClearSeconds: Int { UserDefaults.standard.integer(forKey: SettingsKey.clipboardClearSeconds) }
    static var stepUpHighRisk: Bool { UserDefaults.standard.bool(forKey: SettingsKey.stepUpHighRisk) }
    static var stepUpAll: Bool { UserDefaults.standard.bool(forKey: SettingsKey.stepUpAll) }
}

// MARK: - Clipboard

@MainActor
final class ClipboardGuard {
    static let shared = ClipboardGuard()

    private var ownedChangeCount: Int?
    private var clearTask: Task<Void, Never>?

    func copy(_ value: String, sensitive: Bool) {
        let pasteboard = NSPasteboard.general
        // Don't push to other devices via Universal Clipboard.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        var types: [NSPasteboard.PasteboardType] = [.string]
        if sensitive {
            // nspasteboard.org conventions: well-behaved clipboard managers skip these.
            types += [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
                      NSPasteboard.PasteboardType("org.nspasteboard.TransientType")]
        }
        pasteboard.declareTypes(types, owner: nil)
        pasteboard.setString(value, forType: .string)
        if sensitive {
            for type in types.dropFirst() { pasteboard.setString("", forType: type) }
        }
        ownAndScheduleClear(pasteboard)
    }

    /// Document scans and QR codes: concealed from clipboard managers and cleared like any secret.
    func copyImage(_ data: Data, png: Bool) {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let imageType: NSPasteboard.PasteboardType = png ? .png : NSPasteboard.PasteboardType("public.jpeg")
        let concealed = [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
                         NSPasteboard.PasteboardType("org.nspasteboard.TransientType")]
        pasteboard.declareTypes([imageType, .tiff] + concealed, owner: nil)
        pasteboard.setData(data, forType: imageType)
        if let tiff = NSImage(data: data)?.tiffRepresentation { pasteboard.setData(tiff, forType: .tiff) }
        for type in concealed { pasteboard.setString("", forType: type) }
        ownAndScheduleClear(pasteboard)
    }

    private func ownAndScheduleClear(_ pasteboard: NSPasteboard) {
        ownedChangeCount = pasteboard.changeCount

        clearTask?.cancel()
        let seconds = VaultSettings.clipboardClearSeconds
        guard seconds > 0 else { return }
        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.clearIfOwned()
        }
    }

    /// Clears only if the clipboard still holds what *we* put there (spec §7.2).
    func clearIfOwned() {
        defer { ownedChangeCount = nil }
        guard let owned = ownedChangeCount, NSPasteboard.general.changeCount == owned else { return }
        NSPasteboard.general.clearContents()
    }
}

// MARK: - Auto-lock

@MainActor
final class AutoLockMonitor {
    private let onLock: (String) -> Void
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var eventMonitor: Any?
    private var timer: Timer?
    private var lastActivity = Date()

    init(onLock: @escaping (String) -> Void) {
        self.onLock = onLock
    }

    func start() {
        stop()
        lastActivity = Date()

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification, reason: "system sleep")
        observe(workspace, NSWorkspace.screensDidSleepNotification, reason: "display sleep")
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification, reason: "user switch")
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked"), reason: "screen lock")
        observe(distributed, Notification.Name("com.apple.screensaver.didstart"), reason: "screen saver")

        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .mouseMoved]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.lastActivity = Date() }
            return event
        }

        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        timer?.invalidate()
        timer = nil
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, reason: String) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onLock(reason) }
        }
        observers.append((center, token))
    }

    private func tick() {
        if Date().timeIntervalSince(lastActivity) >= Double(VaultSettings.autoLockSeconds) {
            onLock("inactivity")
        }
    }
}
