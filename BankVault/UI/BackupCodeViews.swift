import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Detail

/// Backup codes on an item's detail page: hidden until revealed, click a code to copy it,
/// tick it off once used. "Copy Next" copies the first unused code and ticks it for you.
struct BackupCodesSection: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.uiScale) private var zoom
    let item: OtherItem
    @State private var revealed = false

    var body: some View {
        let left = item.unusedBackupCodes.count
        Section {
            HStack(spacing: 10 * zoom) {
                Image(systemName: left == 0 ? "exclamationmark.octagon.fill" : left <= 2 ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                    .foregroundStyle(left == 0 ? .red : left <= 2 ? .orange : .green)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(left) of \(item.backupCodes.count) unused").zFont(.body, weight: .medium)
                    if left <= 2 {
                        Text(left == 0 ? "All used. Generate new codes in the account's security settings."
                                       : "Running low. Consider generating a new set.")
                            .zFont(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    if revealed { revealed = false; return }
                    Task { revealed = await store.authorizeReveal(risk: .high, reason: "show backup codes for \(item.title)") }
                } label: {
                    Label(revealed ? "Hide" : "Show", systemImage: revealed ? "eye.slash" : "eye")
                }
                .buttonStyle(.zCompact)
                if let next = QuickCopy.nextBackupCode(item) {
                    Button {
                        Task { await next.perform(store) }
                    } label: {
                        Label("Copy Next", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.zCompact)
                    .help("Copies the first unused code and marks it used")
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150 * zoom), spacing: 8 * zoom)], spacing: 8 * zoom) {
                ForEach(Array(item.backupCodes.enumerated()), id: \.element.id) { index, code in
                    BackupCodeChip(index: index + 1, code: code, revealed: revealed,
                                   copy: { copy(code) }, toggleUsed: { toggleUsed(code) })
                }
            }
            .padding(.vertical, 2 * zoom)
        } header: {
            SectionHeader(title: "Backup Codes", icon: "list.number")
        } footer: {
            Text("Each code works once. Tick a code after using it, so you always know how many are left.")
        }
        .task(id: revealed) {
            guard revealed else { return }
            try? await Task.sleep(for: .seconds(30))
            revealed = false
        }
    }

    private func copy(_ code: BackupCode) {
        Task {
            guard await store.authorizeReveal(risk: .high, reason: "copy a backup code for \(item.title)") else { return }
            ClipboardGuard.shared.copy(code.code, sensitive: true)
            ToastCenter.shared.copied("Backup code", sensitive: true)
            store.recordUse(.other(item.id), field: "Backup Code", kind: .backupCode)
        }
    }

    private func toggleUsed(_ code: BackupCode) {
        guard var current = store.contents.otherItems.first(where: { $0.id == item.id }),
              let i = current.backupCodes.firstIndex(where: { $0.id == code.id }) else { return }
        current.backupCodes[i].used.toggle()
        current.backupCodes[i].usedAt = current.backupCodes[i].used ? Date() : nil
        store.upsertOtherItem(current)
    }
}

private struct BackupCodeChip: View {
    let index: Int
    let code: BackupCode
    let revealed: Bool
    let copy: () -> Void
    let toggleUsed: () -> Void
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6 * zoom) {
            Button(action: toggleUsed) {
                Image(systemName: code.used ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(code.used ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.plain)
            .help(code.used ? "Mark as unused" : "Mark as used")

            Button(action: copy) {
                HStack(spacing: 6 * zoom) {
                    Text("\(index)").zFont(.caption2, monospacedDigit: true).foregroundStyle(.tertiary)
                        .zFrame(width: 16, alignment: .trailing)
                    Text(revealed ? code.code : masked)
                        .zFont(.callout, design: .monospaced)
                        .strikethrough(code.used && revealed)
                        .foregroundStyle(code.used ? .tertiary : .primary)
                        .lineLimit(1)
                        .privacySensitive()
                    Spacer(minLength: 0)
                    Image(systemName: "doc.on.doc").zFont(.caption).foregroundStyle(.secondary).opacity(hovering ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(code.used ? "Used\(code.usedAt.map { " on \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""). Click to copy anyway." : "Copy")
        }
        .padding(.horizontal, 9 * zoom)
        .padding(.vertical, 6 * zoom)
        .background(Color.primary.opacity(hovering ? 0.08 : 0.045), in: RoundedRectangle(cornerRadius: 7 * zoom, style: .continuous))
        .opacity(code.used ? 0.6 : 1)
        .onHover { hovering = $0 }
    }

    private var masked: String {
        String(code.code.map { $0 == "-" || $0 == " " ? $0 : "•" })
    }
}

// MARK: - Editor

/// Paste or import the list a site gives you, or add codes one by one.
struct BackupCodesEditor: View {
    @EnvironmentObject private var store: VaultStore
    @Binding var codes: [BackupCode]
    @Environment(\.uiScale) private var zoom
    @State private var newCode = ""
    @State private var visible = false
    @State private var message: String?
    @State private var undo: [BackupCode]?

    var body: some View {
        Section {
            HStack(spacing: 8 * zoom) {
                RowLabel(title: codes.isEmpty ? "No codes yet" : "\(codes.filter { !$0.used }.count) of \(codes.count) unused",
                         icon: "list.number")
                Spacer(minLength: 8)
                Button("Paste List") { importText(NSPasteboard.general.string(forType: .string) ?? "", source: "clipboard") }
                    .buttonStyle(.zCompact)
                Button("Import File…", action: importFile)
                    .buttonStyle(.zCompact)
                if !codes.isEmpty {
                    Button {
                        if visible { visible = false; return }
                        Task { visible = await store.authorizeReveal(risk: .high, reason: "show backup codes") }
                    } label: {
                        Image(systemName: visible ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.zCompact)
                    .help(visible ? "Hide codes" : "Show codes")
                }
            }

            if let note = message {
                HStack(spacing: 8 * zoom) {
                    Image(systemName: "info.circle.fill").foregroundStyle(.tint)
                    Text(note).zFont(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if undo != nil {
                        Button("Undo", action: undoImport).buttonStyle(.zCompact)
                    }
                }
            }

            ForEach(Array(codes.enumerated()), id: \.element.id) { index, code in
                HStack(spacing: 10 * zoom) {
                    Text("\(index + 1)").zFont(.caption, monospacedDigit: true).foregroundStyle(.tertiary)
                        .zFrame(width: 22, alignment: .trailing)
                    Text(visible ? code.code : String(code.code.map { $0 == "-" || $0 == " " ? $0 : "•" }))
                        .zFont(.body, design: .monospaced)
                        .strikethrough(code.used && visible)
                        .foregroundStyle(code.used ? .tertiary : .primary)
                    Spacer()
                    Button {
                        if let i = codes.firstIndex(where: { $0.id == code.id }) {
                            codes[i].used.toggle()
                            codes[i].usedAt = codes[i].used ? Date() : nil
                        }
                    } label: {
                        HStack(spacing: 4 * zoom) {
                            Image(systemName: code.used ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(code.used ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                            Text("Used").zFont(.callout).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(code.used ? "Mark as unused" : "Mark as used")
                    Button(role: .destructive) {
                        codes.removeAll { $0.id == code.id }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove code")
                }
            }

            HStack(spacing: 8 * zoom) {
                Image(systemName: "plus.circle.fill").foregroundStyle(.secondary).zFrame(width: 18)
                TextField("Add a code", text: $newCode, prompt: Text("Type a code and press Return"))
                    .zFont(.body, design: .monospaced)
                    .autocorrectionDisabled()
                    .onSubmit(addTyped)
                if !newCode.isEmpty {
                    Button("Add", action: addTyped).buttonStyle(.zCompact)
                }
            }
        } header: {
            SectionHeader(title: "Backup Codes", icon: "list.number")
        } footer: {
            Text("The one-time codes from the account's 2-step verification settings (Google, Discord, GitHub…). Paste the whole list or import the .txt file the site gave you; headings and numbering are ignored. Delete the downloaded file afterwards.")
        }
    }

    private func undoImport() {
        if let previous = undo { codes = previous }
        undo = nil
        message = nil
    }

    private func addTyped() {
        let t = newCode.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let parsed = BackupCodeParser.parse(t)
        let add = parsed.isEmpty ? [t] : parsed
        for c in add where !codes.contains(where: { $0.code == c }) { codes.append(BackupCode(code: c)) }
        newCode = ""
    }

    private func importText(_ text: String, source: String) {
        let found = BackupCodeParser.parse(text)
        guard !found.isEmpty else {
            message = "No codes found on the \(source)."
            undo = nil
            return
        }
        undo = codes
        if codes.isEmpty {
            message = "Added \(found.count) codes from the \(source)."
        } else {
            // A new list from the site replaces the old one: generating codes invalidates the previous set.
            message = "Replaced \(codes.count) old codes with \(found.count) new ones from the \(source)."
        }
        codes = found.map { BackupCode(code: $0) }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .text]
        panel.allowsMultipleSelection = false
        panel.message = "Choose the backup codes file the site gave you"
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        importText(text, source: "file")
    }
}
