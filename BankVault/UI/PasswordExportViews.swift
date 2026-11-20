import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Exports chosen logins as a CSV that Apple Passwords or Chrome / Google Password Manager can import.
struct PasswordExportSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom

    @State private var format: PasswordExport.Format = .apple
    @State private var logins: [PasswordExport.Login] = []
    @State private var selected: Set<PasswordExport.Login.Source> = []
    @State private var search = ""
    @State private var includeNotes = false
    @State private var includeCodes = false
    @State private var error: String?
    @State private var saved: URL?
    @State private var trashMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14 * zoom) {
            if let saved { finished(saved) } else { chooser }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 720, idealWidth: 820, minHeight: 600, idealHeight: 760)
        .onAppear {
            logins = PasswordExport.logins(store.contents)
            selected = Set(logins.filter(\.hasWebsite).map(\.source))
        }
    }

    private var visible: [PasswordExport.Login] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return logins }
        return logins.filter { "\($0.title) \($0.username) \($0.url) \($0.group)".lowercased().contains(q) }
    }

    private var chosen: [PasswordExport.Login] { logins.filter { selected.contains($0.source) && $0.hasWebsite } }

    // MARK: Choose

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 12 * zoom) {
            HStack(spacing: 10 * zoom) {
                IconTile(symbol: "square.and.arrow.up.fill", color: .blue, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export Passwords").zFont(.title2, weight: .bold)
                    Text("Make a file to import into Apple Passwords or Chrome / Google. Pick exactly which logins go in.")
                        .zFont(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10 * zoom) {
                ZSegmented(selection: $format, options: PasswordExport.Format.allCases.map { ($0, $0.title, nil) })
                Spacer()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).zFrame(width: 200)
            }
            HStack(spacing: 8 * zoom) {
                let shown = visible.filter(\.hasWebsite).map(\.source)
                Button("Select All") { selected.formUnion(shown) }.buttonStyle(.zCompact)
                Button("Select None") { selected.subtract(visible.map(\.source)) }.buttonStyle(.zCompact)
                Spacer()
                Text("\(chosen.count) of \(logins.filter(\.hasWebsite).count) selected")
                    .zFont(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4 * zoom) {
                    let groups = Dictionary(grouping: visible, by: \.group)
                    ForEach(groups.keys.sorted(), id: \.self) { g in
                        Text(g).zFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                            .padding(.top, 8 * zoom).padding(.leading, 4 * zoom)
                        ForEach(groups[g]!) { l in row(l) }
                    }
                }
            }
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))

            VStack(alignment: .leading, spacing: 6 * zoom) {
                Toggle("Include notes", isOn: $includeNotes).zFont(.callout)
                if format == .apple {
                    Toggle("Include 2FA codes (verification code setup keys)", isOn: $includeCodes).zFont(.callout)
                    if includeCodes {
                        Label("The password and its 2FA code would then live in the same place, so one stolen login is enough. Usually better to leave 2FA in Asterism only.",
                              systemImage: "exclamationmark.triangle.fill")
                            .zFont(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Label("Logins without a web address are left out: Apple and Chrome can't import them.", systemImage: "info.circle")
                .zFont(.caption).foregroundStyle(.secondary)
            if let error { Label(error, systemImage: "xmark.octagon.fill").zFont(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Export \(chosen.count)…") { Task { await export() } }
                    .buttonStyle(.zProminent).keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
    }

    private func row(_ l: PasswordExport.Login) -> some View {
        let on = selected.contains(l.source) && l.hasWebsite
        let strength = PasswordStrength.evaluate(l.password, context: [l.title, l.username])
        return HStack(spacing: 10 * zoom) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .zFont(.title3)
                .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            Group {
                switch l.source {
                case .item(let id): EntryIcon(target: .other(id), size: 26) { IconTile(symbol: "key.fill", color: .gray, size: 26) }
                case .bank(let id, _): EntryIcon(target: .bank(id), size: 26) { IconTile(symbol: "building.columns.fill", color: .blue, size: 26) }
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(l.title).zFont(.body, weight: .medium).lineLimit(1)
                Text([l.username.isEmpty ? "No user name" : l.username, l.url.isEmpty ? "" : BrowserSite.site(of: l.url)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !l.hasWebsite { Badge(text: "No website", color: .gray) }
            if strength.isWeak { Badge(text: "Weak", color: .red) }
            if !l.otpauth.isEmpty { Badge(text: "2FA", color: .green).help("Has a 2FA code in Asterism") }
        }
        .padding(.horizontal, 10 * zoom).padding(.vertical, 6 * zoom)
        .contentShape(Rectangle())
        .opacity(l.hasWebsite ? 1 : 0.5)
        .onTapGesture {
            guard l.hasWebsite else { return }
            if selected.contains(l.source) { selected.remove(l.source) } else { selected.insert(l.source) }
        }
    }

    // MARK: Done

    private func finished(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 14 * zoom) {
            Label("Saved \(chosen.count) login\(chosen.count == 1 ? "" : "s") for \(format.title)", systemImage: "checkmark.circle.fill")
                .zFont(.title2, weight: .bold).foregroundStyle(.green)
            Text(url.path).zFont(.caption, design: .monospaced).foregroundStyle(.secondary).textSelection(.enabled)
            VStack(alignment: .leading, spacing: 10 * zoom) {
                if format == .apple {
                    step("1", "Clear the old ones (optional)", "Passwords app → All → click one, press ⌘A, then Delete. They stay in Recently Deleted for 30 days.")
                    step("2", "Import", "Passwords app → File → Import Passwords… → choose this file. It syncs to your iPhone and iPad through iCloud.")
                } else {
                    step("1", "Clear the old ones (optional)", "In each Chrome profile: Settings → Privacy → Delete browsing data → Advanced → All time → only \"Passwords and other sign-in data\". With sync on, this also clears Google Password Manager for that account.")
                    step("2", "Import", "In the profile you want: chrome://password-manager/settings → Import passwords → Select file. Or passwords.google.com → ⚙︎ → Import passwords. Repeat for each profile that needs them.")
                }
                step("3", "Delete this file", "It holds every chosen password unencrypted.")
            }
            .padding(14 * zoom)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
            if let trashMessage { Text(trashMessage).foregroundStyle(.secondary) }
            Text("Also check Downloads, iCloud Drive and the Trash for other copies.").zFont(.callout).foregroundStyle(.secondary)
            Spacer()
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.zBordered)
                Button("Move File to Trash", action: trash).buttonStyle(.zBordered).disabled(trashMessage != nil)
                Spacer()
                Button("Export Another Format") { saved = nil; trashMessage = nil }.buttonStyle(.zBordered)
                Button("Done") { dismiss() }.buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func step(_ n: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10 * zoom) {
            Text(n).zFont(.callout, weight: .bold).foregroundStyle(.white)
                .frame(width: 22 * zoom, height: 22 * zoom).background(.blue, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).zFont(.body, weight: .semibold)
                Text(text).zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    // MARK: Actions

    private func export() async {
        error = nil
        do {
            let context = try await Biometrics.authenticate(reason: "export passwords to a file")
            context.invalidate()
        } catch {
            self.error = "Touch ID is needed to export passwords."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(format.fileName) \(Date().formatted(.iso8601.year().month().day())).csv"
        panel.message = "This file will hold the chosen passwords unencrypted. Delete it after importing."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = PasswordExport.csv(chosen, format: format, notes: includeNotes, codes: format == .apple && includeCodes)
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            store.update(log: "Exported \(chosen.count) passwords for \(format.title)") { _ in }
            saved = url
        } catch {
            self.error = "Couldn't save: \(error.localizedDescription)"
        }
    }

    private func trash() {
        guard let saved else { return }
        do {
            try FileManager.default.trashItem(at: saved, resultingItemURL: nil)
            trashMessage = "✓ Moved to Trash. Empty the Trash to finish."
        } catch {
            trashMessage = "Couldn't move it. Please delete it in Finder."
            NSWorkspace.shared.activateFileViewerSelecting([saved])
        }
    }
}
