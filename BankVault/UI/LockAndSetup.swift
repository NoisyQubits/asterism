import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lock screen

struct AppIconView: View {
    var size: CGFloat = 96
    @Environment(\.uiScale) private var zoom

    var body: some View {
        let s = size * zoom
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: s, height: s)
            .accessibilityHidden(true)
    }
}

struct LockView: View {
    @EnvironmentObject private var store: VaultStore
    @State private var showRecovery = false
    @State private var showRestore = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            AppIconView(size: 112)
            Text("Asterism").zFont(.largeTitle, weight: .semibold).padding(.top, 14)
            Label("Locked", systemImage: "lock.fill")
                .zFont(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            if let warning = store.loadWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .zFont(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .padding(.top, 18)
            }

            Group {
                if store.hasDeviceKey {
                    Button {
                        Task { await store.unlockWithTouchID() }
                    } label: {
                        Label("Unlock with Touch ID", systemImage: "touchid")
                            .zFont(.title3, weight: .semibold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.zProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.extraLarge)
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.busy)
                } else if store.envelope != nil {
                    Text("Touch ID isn't set up for this vault. Use your recovery key.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 28)

            Spacer()

            HStack(spacing: 24) {
                Button { showRecovery = true } label: { Label("Recovery Key", systemImage: "key.horizontal") }
                    .disabled(store.envelope == nil)
                Button { showRestore = true } label: { Label("Restore Backup", systemImage: "externaldrive.badge.timemachine") }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .zFont(.callout)
            .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .task {
            if store.shouldAutoPrompt && store.hasDeviceKey {
                store.shouldAutoPrompt = false
                await store.unlockWithTouchID()
            }
        }
        .sheet(isPresented: $showRecovery) { RecoveryUnlockSheet() }
        .sheet(isPresented: $showRestore) { RestoreBackupSheet() }
    }
}

struct RecoveryUnlockSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Unlock with Recovery Key").zFont(.title2, weight: .bold)
            Text("Enter the 56-character recovery key you stored during setup. After unlocking, Touch ID will be re-enrolled on this Mac and the recovery will be recorded in the vault's activity log.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            RecoveryCodeField(code: $code)
            if let error { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Unlock") {
                    working = true
                    Task {
                        do {
                            let warning = try await store.unlockWithRecoveryKey(code)
                            code = ""
                            dismiss()
                            if let warning { store.errorMessage = warning }
                        } catch {
                            self.error = error.localizedDescription
                        }
                        working = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(code.isEmpty || working)
            }
        }
        .padding(24)
        .zFrame(width: 520)
    }
}

struct RecoveryCodeField: View {
    @Binding var code: String

    var body: some View {
        TextField("XXXX-XXXX-XXXX-…", text: $code, axis: .vertical)
            .zFont(.body, design: .monospaced)
            .textFieldStyle(.roundedBorder)
            .lineLimit(2...3)
            .autocorrectionDisabled()
    }
}

struct RestoreBackupSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State private var fileURL: URL?
    @State private var code = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Restore from Encrypted Backup").zFont(.title2, weight: .bold)
            Text("The backup is fully decrypted and verified with its recovery key before anything is replaced. If a vault already exists here, a copy of it is kept next to the vault file.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose Backup File…") { chooseFile() }
                Text(fileURL?.lastPathComponent ?? "No file selected")
                    .foregroundStyle(fileURL == nil ? .tertiary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text("Recovery key for this backup").zFont(.headline)
            RecoveryCodeField(code: $code)
            if let error { Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Verify & Restore") {
                    guard let fileURL else { return }
                    working = true
                    Task {
                        do {
                            let warning = try await store.restoreBackup(from: fileURL, recoveryCode: code)
                            dismiss()
                            if let warning { store.errorMessage = warning }
                        } catch {
                            self.error = error.localizedDescription
                        }
                        working = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(fileURL == nil || code.isEmpty || working)
            }
        }
        .padding(24)
        .zFrame(width: 540)
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a Asterism backup (.bvault)"
        if panel.runModal() == .OK { fileURL = panel.url }
    }
}

// MARK: - First run

struct SetupView: View {
    enum Step { case welcome, touchID, recovery, preferences }

    @EnvironmentObject private var store: VaultStore
    @State private var step: Step = .welcome
    @State private var pending: PendingKeys?
    @State private var error: String?
    @State private var working = false
    @State private var showRestore = false

    var body: some View {
        VStack {
            switch step {
            case .welcome: welcome
            case .touchID: touchID
            case .recovery:
                if let pending {
                    RecoveryKeyConfirmView(code: pending.recoveryCode, confirmTitle: "Continue") {
                        step = .preferences
                    }
                }
            case .preferences: preferences
            }
        }
        .padding(40)
        .frame(maxWidth: 640, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showRestore) { RestoreBackupSheet() }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppIconView(size: 80)
            Text("Welcome to Asterism").zFont(.largeTitle, weight: .bold)
            VStack(alignment: .leading, spacing: 10) {
                bullet("internaldrive.fill", .blue, "Everything stays on this Mac in one encrypted file. No account, no cloud, no network access.")
                bullet("touchid", .pink, "Unlocking uses Touch ID through the Secure Enclave. Your Mac password is never a fallback.")
                bullet("key.fill", .orange, "You'll get a recovery key. It is the only other way in.")
                bullet("exclamationmark.triangle.fill", .red, "If you lose Touch ID access (e.g. fingerprints are changed) **and** the recovery key, the vault cannot be recovered by anyone.")
            }
            HStack {
                Button("Restore from Backup…") { showRestore = true }.buttonStyle(.link)
                Spacer()
                Button("Get Started") { step = .touchID }
                    .buttonStyle(.zProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
            .padding(.top)
        }
    }

    private var touchID: some View {
        let status = Biometrics.status()
        return VStack(alignment: .leading, spacing: 18) {
            IconTile(symbol: "touchid", color: .pink, size: 64)
            Text("Protect the vault with Touch ID").zFont(.largeTitle, weight: .bold)
            Text("A key is created inside this Mac's Secure Enclave and bound to your currently enrolled fingerprints. You'll be asked to touch the sensor once to prove it works.")
                .foregroundStyle(.secondary)
            Label(status.message, systemImage: status.available ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(status.available ? .green : .red)
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            HStack {
                Button("Back") { step = .welcome }
                Spacer()
                Button(working ? "Creating keys…" : "Create Vault Keys") {
                    working = true
                    error = nil
                    Task {
                        do {
                            pending = try await store.prepareNewVault()
                            step = .recovery
                        } catch {
                            self.error = error.localizedDescription
                        }
                        working = false
                    }
                }
                .buttonStyle(.zProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(!status.available || working)
            }
        }
    }

    @AppStorage(SettingsKey.autoLockSeconds) private var autoLock = 120
    @AppStorage(SettingsKey.clipboardClearSeconds) private var clipboardClear = 20

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 18) {
            IconTile(symbol: "slider.horizontal.3", color: .gray, size: 56)
            Text("A couple of preferences").zFont(.largeTitle, weight: .bold)
            Form {
                AutoLockPicker(selection: $autoLock)
                ClipboardPicker(selection: $clipboardClear)
            }
            .formStyle(.panel)
            .frame(maxHeight: 160)
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Open Vault") {
                    guard let pending else { return }
                    do {
                        try store.commit(pending)
                        self.pending = nil
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .buttonStyle(.zProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func bullet(_ icon: String, _ color: Color, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .center, spacing: 14) {
            IconTile(symbol: icon, color: color, size: 32)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shows a new recovery key and requires the user to type it back before continuing.
struct RecoveryKeyConfirmView: View {
    let code: String
    let confirmTitle: String
    let onConfirmed: () -> Void

    @State private var stored = false
    @State private var typed = ""
    @State private var mismatch = false

    private var groups: [String] { code.split(separator: "-").map(String.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IconTile(symbol: "key.horizontal.fill", color: .orange, size: 56)
            Text("Your recovery key").zFont(.largeTitle, weight: .bold)
            Text("Write this down on paper, or store it somewhere offline you trust. It is shown only now. Asterism does not keep a readable copy.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(horizontalSpacing: 14, verticalSpacing: 10) {
                ForEach(0..<4, id: \.self) { row in
                    GridRow {
                        ForEach(0..<4, id: \.self) { col in
                            let index = row * 4 + col
                            if index < groups.count {
                                Text(groups[index])
                                    .zFont(size: 20, weight: .semibold, design: .monospaced)
                            } else {
                                Color.clear.frame(width: 1, height: 1)
                            }
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            .privacySensitive()

            Toggle("I have stored this recovery key somewhere safe and offline", isOn: $stored)
            if stored {
                Text("Type it back to confirm (dashes optional)").zFont(.headline)
                RecoveryCodeField(code: $typed)
                if mismatch { Label("That doesn't match. Check each group.", systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
            }
            HStack {
                Spacer()
                Button(confirmTitle) {
                    let a = try? RecoveryKey.decode(typed)
                    let b = try? RecoveryKey.decode(code)
                    if a != nil && a == b { typed = ""; onConfirmed() } else { mismatch = true }
                }
                .buttonStyle(.zProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(!stored || typed.isEmpty)
            }
        }
    }
}

struct AutoLockPicker: View {
    @Binding var selection: Int
    var body: some View {
        PickerRow(title: "Auto-Lock", icon: "lock.badge.clock", selection: $selection,
                  options: [(30, "30 seconds"), (60, "1 minute"), (120, "2 minutes"), (300, "5 minutes")])
    }
}

struct ClipboardPicker: View {
    @Binding var selection: Int
    var body: some View {
        PickerRow(title: "Clear Clipboard", icon: "doc.on.clipboard", selection: $selection,
                  options: [(10, "10 seconds"), (20, "20 seconds"), (30, "30 seconds"), (60, "60 seconds"), (0, "Never")])
    }
}
