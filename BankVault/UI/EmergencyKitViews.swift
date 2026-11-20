import AppKit
import PDFKit
import SwiftUI

/// Builds a password-protected PDF for family: what exists, where, and who to call.
struct EmergencyKitSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    @State private var options = EmergencyKitOptions()
    @State private var password = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                form
                Divider()
                footer
            }
            .frame(width: 400 * zoom)
            Divider()
            preview
        }
        .zSheetFrame(minWidth: 900, idealWidth: 980, minHeight: 640, idealHeight: 720)
        .onAppear {
            options = store.contents.emergencyKit
            if password.isEmpty { suggest() }
        }
    }

    private var form: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Emergency Kit").zFont(.title2, weight: .bold)
                    Text("A PDF for someone you trust: your banks, documents, cards and accounts, with what to do. Print it or keep it with your will.")
                        .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
            Section {
                NoteEditor(text: $options.note, placeholder: "Where my recovery key is kept, who to call first, which accounts to close, where the will is…")
            } header: {
                SectionHeader(title: "Message to Family", icon: "envelope.open")
            }
            Section {
                NoteEditor(text: $options.contacts, placeholder: "CA · advisor · lawyer · HR · insurance agent, with phone numbers")
            } header: {
                SectionHeader(title: "People to Contact", icon: "person.2")
            }
            Section {
                Toggle(isOn: $options.includeIDNumbers) { RowLabel(title: "Full ID Numbers", icon: "person.text.rectangle") }
                Toggle(isOn: $options.includeAccountNumbers) { RowLabel(title: "Account Numbers & Customer IDs", icon: "building.columns") }
                Toggle(isOn: $options.includeLogins) { RowLabel(title: "Websites & User Names", icon: "globe") }
                Toggle(isOn: $options.includePasswords) { RowLabel(title: "Passwords, PINs & Backup Codes", icon: "key") }
                    .disabled(!options.includeLogins)
            } header: {
                SectionHeader(title: "Include", icon: "checklist")
            } footer: {
                Text(options.includePasswords
                     ? "Anyone with this PDF and its password can sign in to your accounts. Card numbers, CVVs and card PINs are never included."
                     : "Without passwords, family can still contact each bank and service with the details here. Off: shows the last 4 digits only.")
                    .zFont(.caption).foregroundStyle(options.includePasswords ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Section {
                HStack(spacing: 8) {
                    TextField("PDF password", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .zFont(.body, design: .monospaced)
                        .autocorrectionDisabled()
                    Button { suggest() } label: { Image(systemName: "wand.and.stars") }
                        .buttonStyle(.zSquare)
                        .help("Suggest a password")
                }
            } header: {
                SectionHeader(title: "PDF Password", icon: "lock.doc")
            } footer: {
                Text("Write this on paper and keep it apart from the file. The PDF can't be opened without it. At least 8 characters.")
                    .zFont(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var footer: some View {
        HStack {
            if let error { Text(error).zFont(.caption).foregroundStyle(.red).lineLimit(2) }
            Spacer()
            Button("Cancel", role: .cancel) { saveOptions(); dismiss() }
                .buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
            Button("Save PDF…") { Task { await export() } }
                .buttonStyle(.zProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(password.count < 8 || saving)
        }
        .padding(14 * zoom)
    }

    /// Passwords are never drawn on screen, even when they'll be in the file.
    private var preview: some View {
        var shown = options
        shown.includePasswords = false
        let data = EmergencyKitPDF.make(EmergencyKit.make(store.contents, options: shown), password: nil)
        return VStack(spacing: 0) {
            PDFPreview(data: data)
            if options.includePasswords {
                Label("Passwords are hidden in this preview but will be in the PDF.", systemImage: "eye.slash")
                    .zFont(.caption).foregroundStyle(.secondary)
                    .padding(8 * zoom)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
    }

    private func suggest() {
        password = PasswordGenerator.generate(store.contents.generator).text
        if password.count < 8 { password += String(Int.random(in: 1000...9999)) }
    }

    private func saveOptions() {
        if options != store.contents.emergencyKit { store.update { $0.emergencyKit = options } }
    }

    private func export() async {
        error = nil
        saving = true
        defer { saving = false }
        saveOptions()
        do {
            let context = try await Biometrics.authenticate(reason: "export your emergency kit")
            context.invalidate()
        } catch {
            self.error = "Touch ID is needed to export the kit."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Emergency Kit \(Date().formatted(.iso8601.year().month().day())).pdf"
        panel.message = "The PDF is protected with the password you chose."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = EmergencyKitPDF.make(EmergencyKit.make(store.contents, options: options), password: password)
        do {
            try data.write(to: url, options: .atomic)
            store.update(log: "Exported emergency kit\(options.includePasswords ? " with passwords" : "")") { _ in }
            ToastCenter.shared.show("Emergency Kit saved")
            dismiss()
        } catch {
            self.error = "Couldn't save: \(error.localizedDescription)"
        }
    }
}

private struct NoteEditor: View {
    @Binding var text: String
    let placeholder: String
    @Environment(\.uiScale) private var zoom

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).zFont(.body).foregroundStyle(.tertiary).padding(.top, 1).padding(.leading, 5)
            }
            TextEditor(text: $text)
                .zFont(.body)
                .scrollContentBackground(.hidden)
        }
        .frame(minHeight: 64 * zoom)
    }
}

private struct PDFPreview: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .windowBackgroundColor
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard view.document?.dataRepresentation() != data else { return }
        view.document = PDFDocument(data: data)
    }
}

/// Settings entry for the kit.
struct EmergencyKitSettings: View {
    @State private var showKit = false

    var body: some View {
        Section {
            Button { showKit = true } label: { RowLabel(title: "Create Emergency Kit…", icon: "cross.case") }
                .buttonStyle(.plain)
        } header: {
            SectionHeader(title: "Emergency Kit", icon: "heart.text.square")
        } footer: {
            Text("A password-protected PDF for family, so they can find your banks, documents and accounts if something happens to you.")
                .zFont(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showKit) { EmergencyKitSheet() }
    }
}
