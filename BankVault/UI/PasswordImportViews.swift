import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Imports CSV exports from Apple Passwords, Google, browsers and other managers, several at once.
/// Logins found in more than one export are merged, and logins already in the vault are updated
/// (the old password goes into history) rather than duplicated.
struct PasswordImportSheet: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom

    enum Filter: Hashable { case all, new, update, conflict, same }

    @State private var files: [(url: URL, result: ImportResult)] = []
    @State private var logins: [MergedLogin] = []
    @State private var filter: Filter = .all
    @State private var category = ""
    @State private var reveal = false
    @State private var error: String?
    @State private var done: (added: Int, updated: Int)?
    @State private var trashMessage: String?
    /// Previews only: files to load when the sheet opens.
    var previewFiles: [(name: String, csv: String)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14 * zoom) {
            if let done {
                finished(done)
            } else if logins.isEmpty {
                intro
            } else {
                review
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 760, idealWidth: 860, minHeight: 600, idealHeight: 760)
        .onAppear(perform: loadPreview)
    }

    // MARK: Intro

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14 * zoom) {
            header(subtitle: "Choose one or more exported CSV files. You'll review everything before it's saved.")
            ScrollView {
                VStack(alignment: .leading, spacing: 10 * zoom) {
                    howTo("Apple Passwords", "Passwords app → File → Export All Passwords to File… (older macOS: Safari → File → Export → Passwords).")
                    howTo("Google Password Manager", "passwords.google.com → ⚙︎ Settings → Export passwords. On Android: Google Password Manager → Settings → Export.")
                    howTo("Chrome, Edge, Brave, Arc", "Settings → Passwords (Password Manager) → ⚙︎ or ⋯ → Export passwords.")
                    howTo("Firefox", "about:logins → ⋯ → Export Passwords. Firefox also says when each password last changed.")
                    howTo("Bitwarden, 1Password and others", "Export as CSV (unencrypted).")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14 * zoom)
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
            Label("Choose all your exports together: the same login in several files is saved once, and logins you already have are updated, not duplicated.",
                  systemImage: "square.stack.3d.up")
                .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Label("Export files are unencrypted. Asterism offers to move them to the Trash afterwards.",
                  systemImage: "exclamationmark.triangle.fill")
                .zFont(.callout).foregroundStyle(.orange)
            if let error { Label(error, systemImage: "xmark.octagon.fill").zFont(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Choose Export Files…", action: chooseFiles).buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func header(subtitle: String) -> some View {
        HStack(spacing: 10 * zoom) {
            IconTile(symbol: "square.and.arrow.down.fill", color: .blue, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Import Passwords").zFont(.title2, weight: .bold)
                Text(subtitle).zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func howTo(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).zFont(.body, weight: .semibold)
            Text(text).zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Review

    private var review: some View {
        let counts = Dictionary(grouping: logins, by: \.status).mapValues(\.count)
        let conflicts = logins.filter(\.isConflict).count
        let visible = logins.indices.filter { matches(logins[$0]) }
        let reuse = Dictionary(grouping: logins, by: \.password).mapValues(\.count)
        let selected = logins.filter { $0.selected && $0.status != .same }.count

        return VStack(alignment: .leading, spacing: 12 * zoom) {
            header(subtitle: files.map { "\($0.result.source) (\($0.result.candidates.count))" }.joined(separator: " · "))

            HStack(spacing: 8 * zoom) {
                ZSegmented(selection: $filter, options: [
                    (Filter.all, "All \(logins.count)", nil),
                    (.new, "New \(counts[.new] ?? 0)", nil),
                    (.update, "Changed \(counts[.update] ?? 0)", nil),
                    (.conflict, "Differ \(conflicts)", nil),
                    (.same, "Saved \(counts[.same] ?? 0)", nil),
                ])
                Spacer(minLength: 8)
                Button {
                    if reveal { reveal = false; return }
                    Task { reveal = await store.authorizeReveal(risk: .standard, reason: "show imported passwords") }
                } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                    .buttonStyle(.zCompact)
                    .help(reveal ? "Hide passwords" : "Show passwords")
            }
            Text(filterHelp).zFont(.caption).foregroundStyle(.secondary)

            ScrollView {
                LazyVStack(spacing: 6 * zoom) {
                    ForEach(visible, id: \.self) { i in
                        LoginRow(login: $logins[i], reveal: reveal, reusedCount: reuse[logins[i].password] ?? 1)
                    }
                }
            }

            HStack(spacing: 8 * zoom) {
                Button("Select All") { setVisible(visible, true) }.buttonStyle(.zCompact)
                Button("Select None") { setVisible(visible, false) }.buttonStyle(.zCompact)
                Button("Add File…", action: chooseFiles).buttonStyle(.zCompact)
                Spacer()
                TextField("Category", text: $category, prompt: Text("Category for new items (optional)"))
                    .textFieldStyle(.roundedBorder)
                    .zFrame(width: 250)
            }
            if let error { Label(error, systemImage: "xmark.octagon.fill").zFont(.callout).foregroundStyle(.red) }
            HStack {
                Button("Start Over") { logins = []; files = []; error = nil }.buttonStyle(.zBordered)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button(selected == 0 ? "Import" : "Import \(selected)", action: performImport)
                    .buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
                    .disabled(selected == 0)
            }
        }
    }

    private var filterHelp: String {
        switch filter {
        case .all: return "Ticked logins are added or updated. Already-saved ones are left as they are."
        case .new: return "Not in your vault yet."
        case .update: return "In your vault with a different password. Importing replaces it; the old one stays in history."
        case .conflict: return "Your exports disagree about the password. Pick the one you use now."
        case .same: return "Already in your vault with the same password. Nothing to do."
        }
    }

    private func matches(_ m: MergedLogin) -> Bool {
        switch filter {
        case .all: return true
        case .new: return m.status == .new
        case .update: return m.status == .update
        case .conflict: return m.isConflict
        case .same: return m.status == .same
        }
    }

    private func setVisible(_ indices: [Int], _ value: Bool) {
        for i in indices where logins[i].status != .same { logins[i].selected = value }
    }

    // MARK: Finished

    private func finished(_ counts: (added: Int, updated: Int)) -> some View {
        let report = PasswordHealthReport.make(store.contents)
        let issues = report.needingAttention.count
        return VStack(alignment: .leading, spacing: 14 * zoom) {
            Label("Added \(counts.added) and updated \(counts.updated) login\(counts.added + counts.updated == 1 ? "" : "s")",
                  systemImage: "checkmark.circle.fill")
                .zFont(.title2, weight: .bold).foregroundStyle(.green)
            if counts.updated > 0 {
                Text("Replaced passwords are kept in each item's history.").foregroundStyle(.secondary)
            }
            Text("Now remove the export files. They hold every password unencrypted:")
                .zFont(.callout, weight: .semibold).foregroundStyle(.orange)
            ForEach(files, id: \.url) { f in
                Text(f.url.path).zFont(.caption, design: .monospaced).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let trashMessage { Text(trashMessage).foregroundStyle(.secondary) }
            Text("Also check Downloads, the Trash, iCloud Drive and your phone for other copies.")
                .zFont(.callout).foregroundStyle(.secondary)
            if issues > 0 {
                HStack(spacing: 10 * zoom) {
                    IconTile(symbol: "checkmark.shield.fill", color: .red, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(issues) password\(issues == 1 ? "" : "s") need attention").zFont(.headline)
                        Text("Reused, weak or old. Password Health walks you through changing them, most important first.")
                            .zFont(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(12 * zoom)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
            }
            Spacer()
            HStack {
                Button("Move Files to Trash", action: trash).buttonStyle(.zBordered).disabled(files.isEmpty)
                Spacer()
                if issues > 0 {
                    Button("Done") { nav.section = .otherItems; dismiss() }.buttonStyle(.zBordered)
                    Button("Open Password Health") { nav.section = .health; dismiss() }
                        .buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { nav.section = .otherItems; dismiss() }
                        .buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    // MARK: Actions

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = true
        panel.message = "Choose the CSV files exported from your password managers and browsers"
        guard panel.runModal() == .OK else { return }
        var problems: [String] = []
        for url in panel.urls where !files.contains(where: { $0.url == url }) {
            do {
                files.append((url, try PasswordImporter.load(url, existing: [])))
            } catch {
                problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        error = problems.isEmpty ? nil : problems.joined(separator: "\n")
        remerge()
    }

    private func remerge() {
        // Keep choices the user already made when another file is added.
        let previous = Dictionary(logins.map { ("\($0.url)|\($0.title)|\($0.username)", $0) }, uniquingKeysWith: { a, _ in a })
        logins = PasswordImporter.merge(files.map(\.result), existing: store.contents.otherItems).map { m in
            guard let old = previous["\(m.url)|\(m.title)|\(m.username)"] else { return m }
            var m = m
            m.selected = m.status == .same ? false : old.selected
            if let i = m.options.firstIndex(where: { $0.password == old.password }) { m.choice = i }
            return m
        }
    }

    private func performImport() {
        let sources = Array(Set(files.map(\.result.source))).sorted().joined(separator: ", ")
        if let counts = store.importLogins(logins, category: category.trimmingCharacters(in: .whitespaces), sources: sources) {
            done = counts
            logins = []
        } else {
            error = "Couldn't save. Nothing was imported."
        }
    }

    private func trash() {
        var failed: [URL] = []
        for f in files {
            do { try FileManager.default.trashItem(at: f.url, resultingItemURL: nil) } catch { failed.append(f.url) }
        }
        if failed.isEmpty {
            trashMessage = "✓ Moved to Trash. Empty the Trash to finish."
            files = []
        } else {
            trashMessage = "Couldn't move \(failed.count) file\(failed.count == 1 ? "" : "s"). Please delete them in Finder."
            NSWorkspace.shared.activateFileViewerSelecting(failed)
        }
    }

    private func loadPreview() {
        guard !previewFiles.isEmpty, files.isEmpty else { return }
        for f in previewFiles {
            if let r = try? PasswordImporter.parse(f.csv, existing: []) {
                files.append((URL(fileURLWithPath: "/tmp/\(f.name)"), r))
            }
        }
        remerge()
    }
}

// MARK: - Row

private struct LoginRow: View {
    @Binding var login: MergedLogin
    let reveal: Bool
    let reusedCount: Int
    @Environment(\.uiScale) private var zoom

    var body: some View {
        let same = login.status == .same
        let strength = PasswordStrength.evaluate(login.password, context: [login.title, login.username])
        HStack(spacing: 10 * zoom) {
            Button {
                login.selected.toggle()
            } label: {
                Image(systemName: login.selected ? "checkmark.circle.fill" : "circle")
                    .zFont(.title3)
                    .foregroundStyle(login.selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.plain)
            .disabled(same)

            IconTile(symbol: login.kind.icon, color: login.kind.color, size: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(login.title).zFont(.body, weight: .medium).lineLimit(1)
                Text([login.username.isEmpty ? "No user name" : login.username, login.sources.joined(separator: ", ")]
                    .joined(separator: " · "))
                    .zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4 * zoom) {
                if strength.isWeak { Badge(text: "Weak", color: .red).help(strength.reason ?? "") }
                if reusedCount > 1 { Badge(text: "Used ×\(reusedCount)", color: .orange).help("The same password is used for \(reusedCount) logins") }
            }

            if login.isConflict {
                ZMenuPicker(title: "Password", selection: $login.choice, options: login.options.indices.map { i in
                    (i, optionTitle(login.options[i]))
                })
                .zFrame(width: 230, alignment: .trailing)
            } else {
                Text(reveal ? login.password : String(repeating: "•", count: min(login.password.count, 10)))
                    .zFont(.callout, design: .monospaced).foregroundStyle(.secondary).lineLimit(1)
                    .privacySensitive()
                    .zFrame(width: 230, alignment: .trailing)
            }

            status.zFrame(width: 92, alignment: .trailing)
        }
        .padding(.horizontal, 12 * zoom)
        .padding(.vertical, 7 * zoom)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous))
        .opacity(login.selected || same ? 1 : 0.55)
    }

    @ViewBuilder private var status: some View {
        switch login.status {
        case .new: Badge(text: "New", color: .green)
        case .update: Badge(text: "Changed", color: .blue).help("Replaces the password saved in “\(login.existingTitle)”; the old one stays in history")
        case .same: Text("Already saved").zFont(.caption).foregroundStyle(.secondary)
        }
    }

    private func optionTitle(_ o: MergedLogin.Option) -> String {
        let shown = reveal ? o.password : "•••• " + String(o.password.suffix(2))
        let date = o.changedAt.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        let saved = o.password == login.existingPassword ? " · in vault" : ""
        return "\(shown) · \(o.sources.joined(separator: ", "))\(date)\(saved)"
    }
}

struct Badge: View {
    let text: String
    let color: Color
    @Environment(\.uiScale) private var zoom

    var body: some View {
        Text(text)
            .zFont(.caption2, weight: .bold)
            .foregroundStyle(color)
            .padding(.horizontal, 6 * zoom)
            .padding(.vertical, 2 * zoom)
            .background(color.opacity(0.14), in: Capsule())
            .lineLimit(1)
            .fixedSize()
    }
}
