import AppKit
import SwiftUI

// MARK: - List (inside Password Health)

/// Important accounts that could lock you out: no 2FA, 2FA without backup codes, email without recovery.
struct ProtectionList: View {
    let issues: [ProtectionIssue]
    let ignored: Set<String>
    var showIgnored = false
    @EnvironmentObject private var store: VaultStore
    @Environment(\.uiScale) private var zoom
    @State private var settingUp: ProtectionIssue?
    @State private var addingCodes: ProtectionIssue?
    @State private var addingRecovery: ProtectionIssue?

    var body: some View {
        let shown = issues.filter { ignored.contains($0.id) == showIgnored }
        Group {
            if shown.isEmpty {
                if !showIgnored {
                    Label("Your important accounts have 2FA, backup codes and recovery details saved.", systemImage: "checkmark.circle.fill")
                        .zFont(.callout).foregroundStyle(.secondary)
                        .padding(.vertical, 20 * zoom)
                        .frame(maxWidth: .infinity)
                }
            } else {
                LazyVStack(spacing: 6 * zoom) {
                    ForEach(shown) { issue in
                        ProtectionRow(issue: issue, ignored: ignored.contains(issue.id),
                                      onSetUp: { settingUp = issue },
                                      onCodes: { addingCodes = issue },
                                      onRecovery: { addingRecovery = issue })
                    }
                }
            }
        }
        .sheet(item: $settingUp) { TwoFactorSetupSheet(itemID: $0.itemID) }
        .sheet(item: $addingCodes) { BackupCodesSheet(itemID: $0.itemID) }
        .sheet(item: $addingRecovery) { RecoveryInfoSheet(itemID: $0.itemID) }
    }
}

private struct ProtectionRow: View {
    let issue: ProtectionIssue
    let ignored: Bool
    let onSetUp: () -> Void
    let onCodes: () -> Void
    let onRecovery: () -> Void
    @EnvironmentObject private var store: VaultStore
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 10 * zoom) {
            EntryIcon(target: .other(issue.itemID), size: 28) {
                IconTile(symbol: "key.fill", color: .blue, size: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6 * zoom) {
                    Text(issue.title).zFont(.body, weight: .medium).lineLimit(1)
                    Badge(text: badge.text, color: badge.color)
                }
                Text(explanation).zFont(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            actions
            Button { store.setHealthIgnored(issue.id, !ignored) } label: {
                Image(systemName: ignored ? "eye" : "eye.slash")
            }
            .buttonStyle(.zSquare)
            .help(ignored ? "Check this again" : "Ignore this")
        }
        .padding(.horizontal, 12 * zoom)
        .padding(.vertical, 8 * zoom)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
        .opacity(ignored ? 0.6 : 1)
    }

    private var badge: (text: String, color: Color) {
        switch issue.kind {
        case .noTwoFactor: return ("No 2FA", .red)
        case .noBackupCodes: return ("No Backup Codes", .orange)
        case .fewBackupCodes(let n): return (n == 0 ? "All Codes Used" : "\(n) Code\(n == 1 ? "" : "s") Left", .orange)
        case .noRecovery: return ("No Recovery Info", .purple)
        }
    }

    private var explanation: String {
        switch issue.kind {
        case .noTwoFactor:
            return "Anyone with this password can sign in. Turn on two-step verification, ideally with an authenticator app."
        case .noBackupCodes:
            return "If you lose your phone, backup codes are the way back in. Save them here."
        case .fewBackupCodes:
            return "Generate a fresh set on the site and save them here before you run out."
        case .noRecovery:
            return "Note this account's recovery phone and email, so you can get back in if you're locked out."
        }
    }

    @ViewBuilder private var actions: some View {
        switch issue.kind {
        case .noTwoFactor:
            Menu {
                ForEach(TwoFactorMethod.allCases) { m in
                    Button { store.setTwoFactorNote(m, for: issue.itemID) } label: { Label(m.title, systemImage: m.icon) }
                }
            } label: {
                Text("Already On")
            }
            .menuStyle(.button)
            .buttonStyle(.zBordered)
            .fixedSize()
            .help("Mark how this account's 2FA already works")
            Button("Set Up…", action: onSetUp).buttonStyle(.zProminent)
        case .noBackupCodes, .fewBackupCodes:
            Button("Add Codes…", action: onCodes).buttonStyle(.zProminent)
        case .noRecovery:
            Button("Add Recovery Info…", action: onRecovery).buttonStyle(.zProminent)
        }
    }
}

// MARK: - Turning on 2FA

struct TwoFactorSetupSheet: View {
    let itemID: UUID
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    @State private var showScanner = false
    @State private var codes: [BackupCode] = []

    var body: some View {
        let item = store.contents.otherItems.first { $0.id == itemID }
        let hasCode = item.map { TOTP($0.totp.value) != nil } ?? false
        VStack(alignment: .leading, spacing: 16 * zoom) {
            HStack(spacing: 12 * zoom) {
                EntryIcon(target: .other(itemID), size: 34) { IconTile(symbol: "lock.badge.clock.fill", color: .indigo, size: 34) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Turn On 2FA for \(item?.title ?? "Account")").zFont(.title3, weight: .bold).lineLimit(1)
                    Text("Takes about two minutes. Codes then come from Asterism.").zFont(.callout).foregroundStyle(.secondary)
                }
            }

            StepRow(n: 1, title: "Open the account's security settings",
                    detail: "Sign in, then look for Two-Step Verification, 2FA or Login Verification and choose Authenticator App.") {
                HStack(spacing: 8 * zoom) {
                    if let url = TwoFactorLinks.page(for: item?.url ?? "") {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Label(TwoFactorLinks.pages[BrowserSite.iconSite(of: item?.url ?? "")] != nil ? "Open 2FA Settings" : "Open Website", systemImage: "safari")
                        }
                        .buttonStyle(.zProminent)
                    }
                    if let user = item?.username, !user.isEmpty {
                        Button { ClipboardGuard.shared.copy(user, sensitive: false); ToastCenter.shared.copied("User name", sensitive: false) } label: {
                            Label("Copy User Name", systemImage: "person")
                        }
                        .buttonStyle(.zBordered)
                    }
                }
            }

            StepRow(n: 2, title: "Add the QR code to Asterism",
                    detail: "When the site shows a QR code, take a screenshot of it (⌘⇧4), then add it here. Type the code Asterism shows back into the site.") {
                HStack(spacing: 8 * zoom) {
                    Button { showScanner = true } label: { Label(hasCode ? "Replace Code…" : "Add from Screenshot or Camera…", systemImage: "qrcode.viewfinder") }
                        .buttonStyle(hasCode ? .zBordered : .zProminent)
                    if let item, let totp = TOTP(item.totp.value) {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Label(totp.code(), systemImage: "checkmark.circle.fill")
                                .zFont(.title3, weight: .semibold, design: .monospaced)
                                .foregroundStyle(.green)
                        }
                    }
                }
            }

            StepRow(n: 3, title: "Save the backup codes",
                    detail: "Most sites show one-time backup codes after you turn 2FA on. Paste them or open the file they gave you.") {
                Form { BackupCodesEditor(codes: $codes) }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, -20 * zoom)
                    .frame(minHeight: 230 * zoom)
            }

            HStack {
                Menu {
                    ForEach(TwoFactorMethod.allCases) { m in
                        Button { store.setTwoFactorNote(m, for: itemID); dismiss() } label: { Label(m.title, systemImage: m.icon) }
                    }
                } label: { Text("Uses Something Else") }
                    .menuStyle(.button).buttonStyle(.zBordered).fixedSize()
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Done") {
                    if codes != item?.backupCodes { store.setBackupCodes(codes, for: itemID) }
                    dismiss()
                }
                .buttonStyle(.zProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 600, idealWidth: 660, minHeight: 640, idealHeight: 720)
        .onAppear { codes = item?.backupCodes ?? [] }
        .sheet(isPresented: $showScanner) { AuthenticatorImportSheet() }
    }
}

// MARK: - Backup codes

struct BackupCodesSheet: View {
    let itemID: UUID
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    @State private var codes: [BackupCode] = []

    var body: some View {
        let item = store.contents.otherItems.first { $0.id == itemID }
        VStack(alignment: .leading, spacing: 16 * zoom) {
            HStack(spacing: 12 * zoom) {
                EntryIcon(target: .other(itemID), size: 34) { IconTile(symbol: "list.number", color: .orange, size: 34) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Backup Codes for \(item?.title ?? "Account")").zFont(.title3, weight: .bold).lineLimit(1)
                    Text("Find them in the site's 2FA settings (\"Backup codes\" or \"Recovery codes\"). Generating new ones cancels the old set.")
                        .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8 * zoom) {
                if let url = TwoFactorLinks.page(for: item?.url ?? "") {
                    Button { NSWorkspace.shared.open(url) } label: { Label("Open Security Settings", systemImage: "safari") }
                        .buttonStyle(.zBordered)
                }
            }
            Form { BackupCodesEditor(codes: $codes) }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, -20 * zoom)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Save Codes") { store.setBackupCodes(codes, for: itemID); dismiss() }
                    .buttonStyle(.zProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(codes == item?.backupCodes)
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 520, idealWidth: 580, minHeight: 420, idealHeight: 500)
        .onAppear { codes = item?.backupCodes ?? [] }
    }
}

// MARK: - Recovery info

struct RecoveryInfoSheet: View {
    let itemID: UUID
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    @State private var info = SecretValue()

    var body: some View {
        let item = store.contents.otherItems.first { $0.id == itemID }
        VStack(alignment: .leading, spacing: 16 * zoom) {
            HStack(spacing: 12 * zoom) {
                EntryIcon(target: .other(itemID), size: 34) { IconTile(symbol: "lifepreserver.fill", color: .purple, size: 34) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Recovery Info for \(item?.title ?? "Account")").zFont(.title3, weight: .bold).lineLimit(1)
                    Text("The recovery phone number and email on this account, and anything else the site would ask to let you back in.")
                        .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let url = TwoFactorLinks.page(for: item?.url ?? "") {
                Button { NSWorkspace.shared.open(url) } label: { Label("Check Them in Security Settings", systemImage: "safari") }
                    .buttonStyle(.zBordered)
            }
            Form {
                SecretInput(label: "Recovery Info", secret: $info, icon: "lifepreserver", risk: .high, multiline: true)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(maxHeight: 150 * zoom)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard var current = store.contents.otherItems.first(where: { $0.id == itemID }) else { return }
                    let old = current
                    current.recoveryInfo = info
                    current.recoveryInfo.carryHistory(from: old.recoveryInfo)
                    current.updatedAt = Date()
                    store.upsertOtherItem(current)
                    dismiss()
                }
                .buttonStyle(.zProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(info.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 520, idealWidth: 560, minHeight: 340, idealHeight: 360)
        .onAppear { info = item?.recoveryInfo ?? SecretValue() }
    }
}

/// A numbered step, as in the change-password sheet.
struct StepRow<Content: View>: View {
    @Environment(\.themeAccent) private var accent
    let n: Int
    let title: String
    let detail: String
    @ViewBuilder let content: Content
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(alignment: .top, spacing: 12 * zoom) {
            Text("\(n)")
                .zFont(.callout, weight: .bold)
                .foregroundStyle(.white)
                .zFrame(width: 24, height: 24)
                .background(accent, in: Circle())
            VStack(alignment: .leading, spacing: 8 * zoom) {
                Text(title).zFont(.headline)
                Text(detail).zFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                content
            }
        }
    }
}
