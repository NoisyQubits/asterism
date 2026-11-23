import AppKit
import SwiftUI

/// Finds reused, weak and old passwords and walks through changing them, most important first.
struct PasswordHealthView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @Environment(\.uiScale) private var zoom

    enum Filter: Hashable { case attention, reused, weak, old, protection, ignored }

    @State private var filter: Filter = .attention
    @State private var changing: PasswordEntry?
    @State private var showImport = false

    var body: some View {
        let report = PasswordHealthReport.make(store.contents)
        Group {
            if report.entries.isEmpty {
                ContentUnavailableView {
                    Label("No Passwords Yet", systemImage: "checkmark.shield")
                } description: {
                    Text("Import your passwords from Apple, Google or your browser, and Asterism will check them for reuse and weak ones.")
                } actions: {
                    Button("Import Passwords…") { showImport = true }.buttonStyle(.zProminent)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18 * zoom) {
                        summary(report)
                        ZSegmented(selection: $filter, options: [
                            (Filter.attention, "Needs Attention", nil),
                            (.reused, "Reused", nil),
                            (.weak, "Weak", nil),
                            (.old, "Old", nil),
                            (.protection, "2FA & Recovery", nil),
                            (.ignored, "Ignored", nil),
                        ])
                        content(report)
                    }
                    .frame(maxWidth: 820 * zoom)
                    .padding(.horizontal, 24 * zoom)
                    .padding(.vertical, 20 * zoom)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .sheet(item: $changing) { entry in
            ChangePasswordSheet(entry: entry) { next in changing = next }
        }
        .sheet(isPresented: $showImport) { PasswordImportSheet() }
    }

    // MARK: Summary

    private func summary(_ r: PasswordHealthReport) -> some View {
        let attention = r.needingAttention.count
        let active = r.entries.filter { !r.ignored.contains($0.id) }
        let healthy = active.count - attention
        let reusedAccounts = r.reused.reduce(0) { $0 + $1.count }
        let weak = active.filter { r.weak[$0.id] != nil }.count
        let old = active.filter { r.old.contains($0.id) }.count
        let unknownAge = active.filter { $0.changedAt == nil }.count

        return VStack(alignment: .leading, spacing: 14 * zoom) {
            HStack(alignment: .center, spacing: 14 * zoom) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.1), lineWidth: 7 * zoom)
                    Circle()
                        .trim(from: 0, to: active.isEmpty ? 1 : Double(healthy) / Double(active.count))
                        .stroke(attention == 0 ? Color.green : Color.orange, style: StrokeStyle(lineWidth: 7 * zoom, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(active.isEmpty ? 100 : Int((Double(healthy) / Double(active.count) * 100).rounded()))%")
                        .zFont(.callout, weight: .bold, monospacedDigit: true)
                }
                .zFrame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 3) {
                    Text(attention == 0 ? "All your passwords look good" : "\(attention) of \(active.count) passwords need attention")
                        .zFont(.title3, weight: .semibold)
                    Text(attention == 0 ? "No reused, weak or old passwords."
                                        : "Start at the top: email, Apple and Google accounts first, since they can reset everything else; then banks and payments.")
                        .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10 * zoom) {
                tile("Reused", "\(reusedAccounts)", detail: "\(r.reused.count) password\(r.reused.count == 1 ? "" : "s") shared", color: .orange, filter: .reused)
                tile("Weak", "\(weak)", detail: "easy to guess", color: .red, filter: .weak)
                tile("Old", "\(old)", detail: unknownAge > 0 ? "\(unknownAge) of unknown age" : "over a year", color: .gray, filter: .old)
                let protection = ProtectionReport.make(store.contents)
                tile("2FA & Recovery", "\(protection.active(ignoring: r.ignored).count)",
                     detail: protection.importantCount == 0 ? "lock-out risks" : "\(protection.protectedCount) of \(protection.importantCount) key accounts on",
                     color: .purple, filter: .protection)
                tile("Ignored", "\(r.ignored.count)", detail: "not counted", color: .secondary, filter: .ignored)
            }
        }
    }

    private func tile(_ title: String, _ value: String, detail: String, color: Color, filter f: Filter) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { filter = f }
        } label: {
            VStack(alignment: .leading, spacing: 2 * zoom) {
                Text(value).zFont(.title, weight: .bold, monospacedDigit: true).foregroundStyle(value == "0" ? AnyShapeStyle(.secondary) : AnyShapeStyle(color))
                Text(title).zFont(.callout, weight: .semibold)
                Text(detail).zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12 * zoom)
            .background(Color.primary.opacity(filter == f ? 0.1 : 0.045), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous).strokeBorder(filter == f ? color.opacity(0.6) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Lists

    @ViewBuilder private func content(_ r: PasswordHealthReport) -> some View {
        switch filter {
        case .attention:
            list(r.needingAttention, r, empty: "Nothing needs attention.")
        case .reused:
            if r.reused.isEmpty {
                emptyNote("No password is used more than once.")
            } else {
                ForEach(r.reused.indices, id: \.self) { g in
                    let group = r.reused[g]
                    let s = PasswordStrength.evaluate(group[0].password)
                    VStack(alignment: .leading, spacing: 6 * zoom) {
                        HStack(spacing: 6 * zoom) {
                            Image(systemName: "rectangle.on.rectangle").foregroundStyle(.orange)
                            Text("Same password · \(group.count) accounts").zFont(.headline)
                            if s.isWeak { Badge(text: s.level.title, color: .red) }
                            Spacer()
                        }
                        Text("Give each one its own password. If one site leaks, the others stay safe.")
                            .zFont(.caption).foregroundStyle(.secondary)
                        ForEach(group) { e in row(e, r) }
                    }
                    .padding(12 * zoom)
                    .background(Color.orange.opacity(0.05), in: RoundedRectangle(cornerRadius: 12 * zoom, style: .continuous))
                }
            }
        case .weak:
            list(r.entries.filter { r.weak[$0.id] != nil && !r.ignored.contains($0.id) }.sorted { $0.priority < $1.priority },
                 r, empty: "No weak passwords.")
        case .old:
            list(r.entries.filter { r.old.contains($0.id) && !r.ignored.contains($0.id) }.sorted { ($0.changedAt ?? .distantPast) < ($1.changedAt ?? .distantPast) },
                 r, empty: "No passwords older than a year. Imports from Apple and Google don't say when a password last changed; Asterism tracks it from now on.")
        case .protection:
            VStack(alignment: .leading, spacing: 8 * zoom) {
                Text("Accounts you could get locked out of, or that a stolen password alone would open. Email, Apple and Google accounts first.")
                    .zFont(.caption).foregroundStyle(.secondary)
                ProtectionList(issues: ProtectionReport.make(store.contents).issues, ignored: r.ignored)
            }
        case .ignored:
            let protection = ProtectionReport.make(store.contents).issues.filter { r.ignored.contains($0.id) }
            list(r.entries.filter { r.ignored.contains($0.id) }, r,
                 empty: protection.isEmpty ? "Nothing ignored. Use the eye button on a password you don't want checked, such as an old account you no longer use." : nil)
            ProtectionList(issues: protection, ignored: r.ignored, showIgnored: true)
        }
    }

    @ViewBuilder private func list(_ entries: [PasswordEntry], _ r: PasswordHealthReport, empty: String?) -> some View {
        if entries.isEmpty {
            if let empty { emptyNote(empty) }
        } else {
            LazyVStack(spacing: 6 * zoom) {
                ForEach(entries) { e in row(e, r) }
            }
        }
    }

    private func emptyNote(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .zFont(.callout).foregroundStyle(.secondary)
            .padding(.vertical, 20 * zoom)
            .frame(maxWidth: .infinity)
    }

    private func row(_ e: PasswordEntry, _ r: PasswordHealthReport) -> some View {
        let ignored = r.ignored.contains(e.id)
        return HealthRow(entry: e, issues: r.issues(e), ignored: ignored,
                         onChange: { changing = e },
                         onOpen: { nav.open(e.target, in: store.contents) },
                         onIgnore: { store.setHealthIgnored(e.id, !ignored) })
    }
}

private struct HealthRow: View {
    let entry: PasswordEntry
    let issues: (reused: Int, weak: PasswordStrength.Result?, old: Bool)
    let ignored: Bool
    let onChange: () -> Void
    let onOpen: () -> Void
    let onIgnore: () -> Void
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 10 * zoom) {
            EntryIcon(target: entry.target, size: 28) {
                IconTile(symbol: entry.isBank ? "building.columns.fill" : "key.fill", color: entry.isBank ? .green : .blue, size: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).zFont(.body, weight: .medium).lineLimit(1)
                Text(entry.subtitle.isEmpty ? (entry.host.isEmpty ? "—" : entry.host) : entry.subtitle)
                    .zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4 * zoom) {
                if issues.reused > 1 { Badge(text: "Used ×\(issues.reused)", color: .orange) }
                if let weak = issues.weak { Badge(text: weak.level.title, color: .red).help(weak.reason ?? "") }
                if issues.old, let changed = entry.changedAt { Badge(text: age(changed), color: .gray) }
            }
            Button(action: onOpen) { Image(systemName: "arrow.up.forward.square") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Open in Asterism")
            Button(action: onIgnore) { Image(systemName: ignored ? "eye" : "eye.slash") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help(ignored ? "Check this password again" : "Ignore (for example, an account you no longer use)")
            Button("Change…", action: onChange).buttonStyle(.zCompact)
        }
        .padding(.horizontal, 12 * zoom)
        .padding(.vertical, 8 * zoom)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous))
    }

    private func age(_ date: Date) -> String {
        let years = Int(Date().timeIntervalSince(date) / (365 * 86_400))
        return years >= 1 ? "\(years) yr old" : "Old"
    }
}

// MARK: - Change flow

/// Guides one password change: open the site, use a generated password, save once the site accepts it.
struct ChangePasswordSheet: View {
    @Environment(\.themeAccent) private var accent
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    let entry: PasswordEntry
    /// Called with the next password to fix, or nil to close.
    let onNext: (PasswordEntry?) -> Void

    @State private var newPassword = ""
    @State private var copied: String?
    @State private var saved = false

    var body: some View {
        let report = PasswordHealthReport.make(store.contents)
        VStack(alignment: .leading, spacing: 16 * zoom) {
            header(report)
            if saved {
                savedView(report)
            } else {
                step(1, "Sign in and open the change-password page",
                     detail: entry.isBank ? "Log in to net banking; the option is usually under Profile, Security or Settings."
                                          : "If the page doesn't open directly, look under Account, Security or Privacy.") {
                    FlowLayout(spacing: 8 * zoom) {
                        if let url = entry.changePasswordURL {
                            Button { NSWorkspace.shared.open(url) } label: { Label("Open Change-Password Page", systemImage: "safari") }
                                .buttonStyle(.zProminent)
                        }
                        if let url = entry.websiteURL {
                            Button { NSWorkspace.shared.open(url) } label: { Label("Open Website", systemImage: "globe") }
                                .buttonStyle(.zBordered)
                        }
                        if !entry.username.isEmpty {
                            Button { copy(entry.username, "user name", sensitive: false) } label: {
                                Label(copied == "user name" ? "Copied" : "Copy User Name", systemImage: "person")
                            }
                            .buttonStyle(.zBordered)
                        }
                        Button {
                            Task {
                                guard await store.authorizeReveal(risk: .standard, reason: "copy the current password for \(entry.title)") else { return }
                                copy(entry.password, "current", sensitive: true)
                            }
                        } label: {
                            Label(copied == "current" ? "Copied" : "Copy Current Password", systemImage: "key")
                        }
                        .buttonStyle(.zBordered)
                    }
                }

                step(2, "Use a new password", detail: "Made with your Password Generator settings. You can edit it or type your own.") {
                    newPasswordEditor(report)
                }

                step(3, "Save it here once the site accepts it",
                     detail: "Your current password stays in this item's history, in case the change didn't go through.") {
                    HStack {
                        Spacer()
                        Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                        Button("Save New Password", action: save)
                            .buttonStyle(.zProminent)
                            .keyboardShortcut("s", modifiers: .command)
                            .disabled(newPassword.isEmpty || newPassword == entry.password)
                    }
                }
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 600, idealWidth: 660, minHeight: 520, idealHeight: 600)
        .onAppear { if newPassword.isEmpty { regenerate() } }
    }

    private func header(_ r: PasswordHealthReport) -> some View {
        let i = r.issues(entry)
        return HStack(spacing: 12 * zoom) {
            EntryIcon(target: entry.target, size: 34) {
                IconTile(symbol: entry.isBank ? "building.columns.fill" : "key.fill", color: entry.isBank ? .green : .blue, size: 34)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Change Password for \(entry.title)").zFont(.title3, weight: .bold).lineLimit(1)
                HStack(spacing: 6 * zoom) {
                    Text(entry.subtitle.isEmpty ? entry.host : entry.subtitle).zFont(.callout).foregroundStyle(.secondary).lineLimit(1)
                    if i.reused > 1 { Badge(text: "Used ×\(i.reused)", color: .orange) }
                    if let w = i.weak { Badge(text: w.level.title, color: .red) }
                    if i.old { Badge(text: "Old", color: .gray) }
                }
            }
        }
    }

    private func step<Content: View>(_ n: Int, _ title: String, detail: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12 * zoom) {
            Text("\(n)")
                .zFont(.callout, weight: .bold)
                .foregroundStyle(.white)
                .zFrame(width: 24, height: 24)
                .background(accent, in: Circle())
            VStack(alignment: .leading, spacing: 8 * zoom) {
                Text(title).zFont(.headline)
                Text(detail).zFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                content()
            }
        }
    }

    private func newPasswordEditor(_ r: PasswordHealthReport) -> some View {
        let strength = PasswordStrength.evaluate(newPassword, context: [entry.title, entry.username])
        let clash = r.entries.first { $0.password == newPassword && $0.id != entry.id }
        return VStack(alignment: .leading, spacing: 8 * zoom) {
            HStack(spacing: 8 * zoom) {
                TextField("New password", text: $newPassword)
                    .textFieldStyle(.plain)
                    .zFont(.title3, design: .monospaced)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .padding(.horizontal, 12 * zoom)
                    .padding(.vertical, 9 * zoom)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))
                Button(action: regenerate) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.zSquare)
                    .help("Generate another")
                Button { copy(newPassword, "new", sensitive: true) } label: {
                    Label(copied == "new" ? "Copied" : "Copy", systemImage: copied == "new" ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.zBordered)
                .disabled(newPassword.isEmpty)
            }
            HStack(spacing: 6 * zoom) {
                Badge(text: strength.level.title, color: [Color.red, .red, .orange, .green, .green][strength.level.rawValue])
                if let reason = strength.reason { Text(reason).zFont(.caption).foregroundStyle(.secondary) }
                if let clash { Text("Already used for \(clash.title)").zFont(.caption, weight: .semibold).foregroundStyle(.orange) }
                if newPassword == entry.password { Text("Same as the current password").zFont(.caption, weight: .semibold).foregroundStyle(.orange) }
            }
        }
    }

    private func savedView(_ r: PasswordHealthReport) -> some View {
        let next = r.needingAttention.first { $0.id != entry.id }
        return VStack(alignment: .leading, spacing: 12 * zoom) {
            Label("New password saved", systemImage: "checkmark.circle.fill")
                .zFont(.title3, weight: .bold).foregroundStyle(.green)
            Text("If your browser or phone offers to update its saved password, accept it, or remove the old one there, so it doesn't keep filling the old password.")
                .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(next == nil ? "That was the last one. Nice work." : "\(r.needingAttention.count) left to go.")
                .zFont(.callout)
            Spacer()
            HStack {
                Spacer()
                Button("Done") { onNext(nil) }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                if let next {
                    Button("Next: \(next.title)") { onNext(next) }
                        .buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private func regenerate() {
        var password = ""
        for _ in 0..<5 {   // avoid handing out a password that's already in use
            password = PasswordGenerator.generate(store.contents.generator).text
            if !store.contents.otherItems.contains(where: { $0.password.value == password }) { break }
        }
        newPassword = password
        copied = nil
    }

    private func copy(_ value: String, _ what: String, sensitive: Bool) {
        ClipboardGuard.shared.copy(value, sensitive: sensitive)
        copied = what
    }

    private func save() {
        if store.changePassword(entry, to: newPassword) {
            saved = true
            ToastCenter.shared.show("Password changed for \(entry.title)", icon: "checkmark.shield.fill")
        }
    }
}
