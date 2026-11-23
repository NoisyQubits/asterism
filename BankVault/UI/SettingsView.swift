import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: VaultStore
    @AppStorage(SettingsKey.autoLockSeconds) private var autoLock = 120
    @AppStorage(SettingsKey.clipboardClearSeconds) private var clipboardClear = 20
    @AppStorage(SettingsKey.stepUpHighRisk) private var stepUpHighRisk = true
    @AppStorage(SettingsKey.stepUpAll) private var stepUpAll = false
    @AppStorage(SettingsKey.hideFromCapture) private var hideFromCapture = true
    @AppStorage(SettingsKey.menuBarIcon) private var menuBarIcon = true
    @AppStorage(SettingsKey.quickAccessHotKey) private var quickHotKey = true
    @AppStorage(SettingsKey.trackUsage) private var trackUsage = true
    @AppStorage(SettingsKey.accent) private var accent = AppTheme.Accent.system.rawValue
    @AppStorage(SettingsKey.appearance) private var appearance = AppTheme.Appearance.system.rawValue
    @State private var confirmClearUsage = false

    @State private var working = false
    @State private var rotation: IdentifiedPending?
    @State private var showRestore = false
    @State private var showImport = false
    @State private var showExport = false
    @State private var showAuthImport = false
    @State private var showAuthExport = false
    @State private var integrityReport: [String]?
    @State private var confirmPurge = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    ZSegmented(selection: $appearance, options: AppTheme.Appearance.allCases.map { ($0.rawValue, $0.title, nil) })
                        .zFrame(width: 260)
                } label: { RowLabel(title: "Appearance", icon: "circle.lefthalf.filled") }
                LabeledContent {
                    AccentPicker(selection: $accent)
                } label: { RowLabel(title: "Accent Colour", icon: "paintpalette") }
            } header: {
                SectionHeader(title: "Appearance", icon: "paintbrush")
            }

            Section {
                AutoLockPicker(selection: $autoLock)
                ClipboardPicker(selection: $clipboardClear)
                Toggle(isOn: $stepUpHighRisk) { RowLabel(title: "Touch ID for PINs, CVV & Answers", icon: "touchid") }
                Toggle(isOn: $stepUpAll) { RowLabel(title: "Touch ID for Every Secret", icon: "lock.shield") }
                Toggle(isOn: $hideFromCapture) { RowLabel(title: "Hide from Screen Capture", icon: "eye.slash") }
                Toggle(isOn: $trackUsage) { RowLabel(title: "Track What You Copy", icon: "chart.bar") }
                if !store.contents.usage.isEmpty {
                    LabeledContent {
                        Button("Clear…", role: .destructive) { confirmClearUsage = true }.buttonStyle(.zCompact)
                    } label: {
                        RowLabel(title: "Usage History · \(store.contents.usage.count) copies", icon: "clock.arrow.circlepath")
                    }
                }
            } header: {
                SectionHeader(title: "Privacy", icon: "hand.raised")
            } footer: {
                Text("The vault also locks on sleep, screen lock and user switch. Copied secrets are cleared only if they're still on the clipboard and aren't shared via Universal Clipboard. Usage tracking keeps which entry and field you copied and when, never the value, encrypted in your vault; it powers the Dashboard.")
                    .zFont(.caption).foregroundStyle(.secondary)
            }

            SiteIconSettings()

            EmergencyKitSettings()

            Section {
                Toggle(isOn: $menuBarIcon) { RowLabel(title: "Show in Menu Bar", icon: "menubar.rectangle") }
                Toggle(isOn: $quickHotKey) { RowLabel(title: "Quick Access Shortcut  ⌃⌥⌘V", icon: "command") }
            } header: {
                SectionHeader(title: "Quick Access", icon: "bolt")
            } footer: {
                Text("Search and copy from any app without opening the main window. With the menu bar icon on, closing the window keeps Asterism running; auto-lock still applies.")
                    .zFont(.caption).foregroundStyle(.secondary)
            }

            Section {
                LabeledContent {
                    if let date = store.deviceKeyCreatedAt {
                        Text("Enrolled \(date.formatted(date: .abbreviated, time: .omitted))")
                    } else {
                        Text("Not enrolled").foregroundStyle(.orange)
                    }
                } label: { RowLabel(title: "Touch ID", icon: "touchid") }
                LabeledContent {
                    Text(store.recoveryKeyCreatedAt?.formatted(date: .abbreviated, time: .omitted) ?? "—")
                } label: { RowLabel(title: "Recovery Key", icon: "key.horizontal") }
                actionRow("Re-enroll Touch ID", icon: "arrow.triangle.2.circlepath") {
                    run { try await store.reenrollTouchID(); message = "Touch ID re-enrolled." }
                }
                actionRow("Rotate Keys & New Recovery Key…", icon: "key.viewfinder") {
                    run { rotation = IdentifiedPending(pending: try await store.prepareKeyRotation()) }
                }
            } header: {
                SectionHeader(title: "Keys", icon: "key")
            } footer: {
                Text("Re-enroll after changing fingerprints. Rotating issues a new recovery key; the old one will only open older backups.")
                    .zFont(.caption).foregroundStyle(.secondary)
            }
            .disabled(working)

            Section {
                LabeledContent {
                    if let last = UserDefaults.standard.object(forKey: SettingsKey.lastBackupAt) as? Date {
                        Text(last.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        Text("Never").foregroundStyle(.orange)
                    }
                } label: { RowLabel(title: "Last Backup", icon: "clock") }
                actionRow("Back Up Now…", icon: "externaldrive.badge.plus", action: backup)
                actionRow("Restore from Backup…", icon: "externaldrive.badge.timemachine") { showRestore = true }
                actionRow("Import Passwords…", icon: "square.and.arrow.down") { showImport = true }
                actionRow("Export Passwords for Apple / Chrome…", icon: "square.and.arrow.up") { showExport = true }
                actionRow("Import Authenticator Codes…", icon: "lock.badge.clock") { showAuthImport = true }
                actionRow("Export Authenticator Codes…", icon: "qrcode") { showAuthExport = true }
            } header: {
                SectionHeader(title: "Backup & Import", icon: "externaldrive")
            } footer: {
                Text("Backups are the encrypted vault file. Restoring on a new Mac needs the recovery key that was current at the time.")
                    .zFont(.caption).foregroundStyle(.secondary)
            }

            Section {
                actionRow("Verify Vault Integrity", icon: "checkmark.seal") { integrityReport = store.verifyIntegrity() }
                LabeledContent {
                    Text("\(store.contents.historyEntryCount)")
                } label: { RowLabel(title: "Stored Previous Values", icon: "clock.arrow.circlepath") }
                Button(role: .destructive) { confirmPurge = true } label: {
                    Label("Delete All Secret History…", systemImage: "trash").foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .disabled(store.contents.historyEntryCount == 0)
            } header: {
                SectionHeader(title: "Maintenance", icon: "wrench.and.screwdriver")
            }

            Section {
                DisclosureGroup {
                    ForEach(store.contents.activity.prefix(100)) { entry in
                        LabeledContent(entry.message, value: entry.date.formatted(date: .abbreviated, time: .shortened))
                    }
                } label: {
                    RowLabel(title: "Recent Activity (\(store.contents.activity.count))", icon: "list.bullet.rectangle")
                }
            } header: {
                SectionHeader(title: "Activity", icon: "waveform.path.ecg")
            }

            Section {
                LabeledContent {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                } label: { RowLabel(title: "Version", icon: "info.circle") }
                actionRow("Show Vault File in Finder", icon: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.files.vaultURL])
                }
                DisclosureGroup {
                    Text(Self.architecture).zFont(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                } label: {
                    RowLabel(title: "Security Architecture", icon: "lock.shield")
                }
            } header: {
                SectionHeader(title: "About", icon: "app.badge")
            }
        }
        .formStyle(.panel)
        .sheet(item: $rotation) { wrapped in
            VStack {
                RecoveryKeyConfirmView(code: wrapped.pending.recoveryCode, confirmTitle: "Activate New Keys") {
                    do {
                        try store.commit(wrapped.pending, logMessage: "Keys rotated; new recovery key issued")
                        message = "New keys are active. Make a fresh backup. Older backups still need the old recovery key."
                    } catch {
                        store.errorMessage = error.localizedDescription
                    }
                    rotation = nil
                }
                HStack {
                    Button("Cancel. Keep current keys") { rotation = nil }.buttonStyle(.link)
                    Spacer()
                }
            }
            .padding(30)
            .zFrame(width: 620)
        }
        .sheet(isPresented: $showRestore) { RestoreBackupSheet() }
        .sheet(isPresented: $showImport) { PasswordImportSheet() }
        .sheet(isPresented: $showExport) { PasswordExportSheet() }
        .sheet(isPresented: $showAuthImport) { AuthenticatorImportSheet() }
        .sheet(isPresented: $showAuthExport) { OTPExportSheet() }
        .alert("Integrity Check", isPresented: Binding(get: { integrityReport != nil }, set: { if !$0 { integrityReport = nil } })) {
            Button("OK") {}
        } message: {
            Text((integrityReport ?? []).joined(separator: "\n"))
        }
        .alert("Asterism", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog("Clear usage history?", isPresented: $confirmClearUsage) {
            Button("Clear", role: .destructive) { store.clearUsage() }
        } message: {
            Text("The Dashboard's Most Used, 2FA Codes and Activity start over. Your passwords and codes aren't touched.")
        }
        .confirmationDialog("Delete all previous passwords and PINs?", isPresented: $confirmPurge) {
            Button("Delete All History", role: .destructive) { store.purgeAllHistory() }
        } message: {
            Text("This permanently removes every stored previous value from the vault. Encrypted backups made earlier still contain them.")
        }
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                RowLabel(title: title, icon: icon)
                Spacer()
                Image(systemName: "chevron.right").zFont(.caption, weight: .semibold).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func run(_ action: @escaping () async throws -> Void) {
        working = true
        Task {
            do { try await action() } catch VaultError.authenticationCancelled {} catch { store.errorMessage = error.localizedDescription }
            working = false
        }
    }

    private func backup() {
        let panel = NSSavePanel()
        let stamp = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "BankVault-\(stamp).bvault"
        panel.message = "Save an encrypted backup. Choose an external drive or other offline location."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportBackup(to: url)
            message = "Encrypted backup saved to \(url.lastPathComponent)."
        } catch {
            store.errorMessage = error.localizedDescription
        }
    }

    private static let architecture = """
    • All records (names, account numbers, notes, secrets and history) are serialised and sealed with AES-256-GCM under a random 256-bit vault key. The ciphertext is bound to this vault's ID.
    • The vault key is wrapped twice:
      1. To a P-256 key that lives in this Mac's Secure Enclave and can only be used after Touch ID with the currently enrolled fingerprints (ECDH + HKDF-SHA256 + AES-GCM).
      2. To your 256-bit recovery key (HKDF-SHA256 + AES-GCM).
    • Only the encrypted file and a small header (format version, vault ID, dates, wrapped keys) are stored on disk. There is no database, journal, search index or cache on disk.
    • The app is sandboxed with no network entitlement.
    • While unlocked, decrypted data is held in memory. "Require Touch ID to reveal" is an extra check in the app, not a separate layer of encryption.
    • Not protected: malware running as you, a compromised macOS session, or someone using your Mac while the vault is unlocked.
    """
}

private struct IdentifiedPending: Identifiable {
    let id = UUID()
    let pending: PendingKeys
}
