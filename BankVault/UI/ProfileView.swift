import AppKit
import SwiftUI

// MARK: - Avatar

struct ProfileAvatar: View {
    let profile: Profile
    var size: CGFloat = 30
    @Environment(\.uiScale) private var zoom

    var body: some View {
        let s = size * zoom
        Group {
            if let photo = profile.photo, let image = DocImageCache.shared.image(photo) {
                Image(nsImage: image).resizable().scaledToFill()
            } else if !profile.name.isEmpty {
                let initials = profile.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
                Text(initials)
                    .font(.system(size: s * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.purple.gradient)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: s * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.purple.gradient)
            }
        }
        .frame(width: s, height: s)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.panelStroke))
        .accessibilityHidden(true)
    }
}

// MARK: - Profile page

struct ProfileView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @Environment(\.uiScale) private var zoom
    @State private var editing: IdentifiedProfile?

    /// Saves the social and research links as a bookmarks file for Chrome or Safari.
    private func exportLinks(_ p: Profile) {
        guard p.links.contains(where: { $0.url != nil }) else {
            ToastCenter.shared.show("Add links in Edit → Social & Research Links first", icon: "link")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Profile Links.html"
        panel.message = "Only your public profile links are saved. Import this file into Chrome or Safari."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(p.linksBookmarkFile().utf8).write(to: url, options: .atomic)
            ToastCenter.shared.show("Saved \(p.links.count) link\(p.links.count == 1 ? "" : "s")", icon: "bookmark.fill")
        } catch {
            ToastCenter.shared.show("Couldn't save: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
        }
    }

    var body: some View {
        let c = store.contents
        let p = c.profile
        let ids = Profile.idKinds.compactMap { kind in c.profileDocument(kind).map { (kind, $0) } }

        VStack(spacing: 0) {
            DetailActionBar(quick: QuickCopy.list(
                QuickCopy("Name", icon: "person", value: p.name),
                QuickCopy("Email", icon: "envelope", value: p.primaryEmail),
                QuickCopy("Phone", icon: "phone", value: p.primaryPhone),
                QuickCopy("DOB", icon: "gift", value: p.dob)
            ), onEdit: { editing = IdentifiedProfile(profile: p) }, menu: [
                MenuAction(title: "Copy Contact Card", icon: "person.text.rectangle") {
                    ClipboardGuard.shared.copy(contactCard(p), sensitive: false)
                    ToastCenter.shared.copied("Contact card", sensitive: false)
                },
                MenuAction(title: "Export Links as Bookmarks…", icon: "bookmark") { exportLinks(p) },
            ])

            Form {
                Section {
                    VStack(spacing: 8 * zoom) {
                        ProfileAvatar(profile: p, size: 96)
                            .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                            .padding(.bottom, 4 * zoom)
                        Text(p.name.isEmpty ? "Your Name" : p.name)
                            .zFont(.title, weight: .bold)
                            .foregroundStyle(p.name.isEmpty ? .tertiary : .primary)
                            .textSelection(.enabled)
                        let facts = [p.age.map { "\($0) years" }, p.sex.isEmpty ? nil : p.sex,
                                     p.bloodGroup.isEmpty ? nil : "Blood \(p.bloodGroup)"].compactMap { $0 }
                        if !facts.isEmpty {
                            Text(facts.joined(separator: "  ·  ")).foregroundStyle(.secondary)
                        }
                        if p.isEmpty {
                            Button {
                                editing = IdentifiedProfile(profile: p)
                            } label: {
                                Label("Set Up Profile", systemImage: "pencil")
                            }
                            .buttonStyle(.zProminent)
                            .padding(.top, 6 * zoom)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8 * zoom)
                }

                Section {
                    FieldRow(label: "Full Name", value: p.name, icon: "person")
                    if !p.dob.isEmpty {
                        ProfileValueRow(label: "Date of Birth", icon: "gift", value: p.dob,
                                        note: p.age.map { "\($0) yrs" })
                    }
                    FieldRow(label: "Sex", value: p.sex, icon: "person.fill.questionmark", copyable: false)
                    FieldRow(label: "Blood Group", value: p.bloodGroup, icon: "drop", copyable: false)
                    FieldRow(label: "Father's Name", value: p.fatherName, icon: "person.2")
                    FieldRow(label: "Mother's Name", value: p.motherName, icon: "person.2")
                    FieldRow(label: "Nationality", value: p.nationality, icon: "flag", copyable: false)
                } header: {
                    SectionHeader(title: "Personal", icon: "person.text.rectangle")
                }

                Section {
                    ForEach(p.phones.filter { !$0.value.isEmpty }) { entry in
                        ProfileValueRow(label: entry.label.isEmpty ? "Phone" : entry.label, icon: "phone", value: entry.value,
                                        mono: true, link: URL(string: "tel:\(entry.value.filter { $0.isNumber || $0 == "+" })"))
                    }
                    ForEach(p.emails.filter { !$0.value.isEmpty }) { entry in
                        ProfileValueRow(label: entry.label.isEmpty ? "Email" : entry.label, icon: "envelope", value: entry.value,
                                        link: URL(string: "mailto:\(entry.value)"))
                    }
                    if !p.address.isEmpty {
                        ProfileAddressRow(address: p.address)
                    }
                } header: {
                    SectionHeader(title: "Contact", icon: "phone")
                }

                ForEach(ProfileLinkKind.Group.allCases, id: \.self) { group in
                    let links = p.links.filter { $0.kind.group == group && !$0.value.isEmpty }
                    if !links.isEmpty {
                        Section {
                            ForEach(links) { link in
                                ProfileValueRow(label: link.title, icon: link.kind.symbol, value: link.display,
                                                link: link.url, copyText: link.url?.absoluteString ?? link.value)
                            }
                        } header: {
                            SectionHeader(title: group == .other ? "Links" : group.rawValue,
                                          icon: group == .research ? "graduationcap" : group == .social ? "person.2.wave.2" : "link")
                        }
                    }
                }

                Section {
                    ForEach(ids, id: \.0) { kind, doc in
                        IDNumberRow(kind: kind, doc: doc) { nav.open(.document(doc.id), in: c) }
                    }
                    if ids.isEmpty {
                        Text("Your Aadhaar, PAN, passport and licence numbers appear here once you add them in Documents.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    SectionHeader(title: "ID Numbers", icon: "number")
                } footer: {
                    if !ids.isEmpty {
                        Text("Read from your documents, so they're always up to date. Click the arrow to open a document.")
                    }
                }

                if !p.customFields.isEmpty {
                    Section {
                        ForEach(p.customFields) { CustomFieldRow(field: $0) }
                    } header: {
                        SectionHeader(title: "More", icon: "list.bullet.rectangle")
                    }
                }

                if !p.notes.isEmpty {
                    Section {
                        Text(p.notes).textSelection(.enabled).foregroundStyle(.secondary)
                    } header: {
                        SectionHeader(title: "Notes", icon: "note.text")
                    }
                }
            }
            .formStyle(.panel)
        }
        .sheet(item: $editing) { item in
            ProfileEditorView(original: item.profile) { store.updateProfile($0) }
        }
    }

    /// Plain-text card for pasting into forms or messages. No ID numbers.
    private func contactCard(_ p: Profile) -> String {
        var lines: [String] = []
        if !p.name.isEmpty { lines.append(p.name) }
        if !p.dob.isEmpty { lines.append("DOB: \(p.dob)") }
        for e in p.phones where !e.value.isEmpty { lines.append("\(e.label.isEmpty ? "Phone" : e.label): \(e.value)") }
        for e in p.emails where !e.value.isEmpty { lines.append("\(e.label.isEmpty ? "Email" : e.label): \(e.value)") }
        if !p.address.isEmpty { lines.append("Address: \(p.address.replacingOccurrences(of: "\n", with: ", "))") }
        return lines.joined(separator: "\n")
    }
}

private struct IdentifiedProfile: Identifiable {
    let id = UUID()
    let profile: Profile
}

/// Value row with copy on hover and an optional small note (age) and link (mailto:, tel:).
struct ProfileValueRow: View {
    let label: String
    let icon: String
    let value: String
    var note: String?
    var mono = false
    var link: URL?
    /// What Copy puts on the clipboard, when it differs from what's shown (a link's full address).
    var copyText: String?
    @State private var hovering = false

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                if let note { Text(note).zFont(.caption).foregroundStyle(.tertiary) }
                Text(value).zFont(.body, design: mono ? .monospaced : nil).textSelection(.enabled)
                if let link {
                    Button { NSWorkspace.shared.open(link) } label: {
                        Image(systemName: "arrow.up.forward.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .opacity(hovering ? 1 : 0)
                    .help(link.scheme == "mailto" ? "Write an email" : link.scheme == "tel" ? "Call" : "Open \(link.host() ?? "link")")
                }
                CopyButton(sensitive: false, field: label) { copyText ?? value }.opacity(hovering ? 1 : 0)
            }
        } label: {
            RowLabel(title: label, icon: icon)
        }
        .onHover { hovering = $0 }
    }
}

private struct ProfileAddressRow: View {
    let address: String
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * zoom) {
            HStack {
                RowLabel(title: "Address", icon: "house")
                Spacer()
                CopyButton(sensitive: false, field: "Address") { address }.opacity(hovering ? 1 : 0)
            }
            Text(address).textSelection(.enabled).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 26 * zoom)
        }
        .onHover { hovering = $0 }
    }
}

/// An ID number from a document: masked, with reveal and copy, and a link to the document.
private struct IDNumberRow: View {
    let kind: DocumentKind
    let doc: IDDocument
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            SecretRow(label: kind.numberLabel, secret: SecretValue(doc.number), icon: kind.icon,
                      style: kind == .aadhaar ? .cardNumber : .tail)
            Button(action: open) {
                Image(systemName: "chevron.right.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Open \(doc.displayName)")
        }
    }
}

// MARK: - Editor

struct ProfileEditorView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    let original: Profile
    let onSave: (Profile) -> Void
    @State private var draft: Profile
    @State private var fillMessage: String?

    init(original: Profile, onSave: @escaping (Profile) -> Void) {
        self.original = original
        self.onSave = onSave
        var p = original
        if p.emails.isEmpty { p.emails = [ContactEntry(label: "Personal")] }
        if p.phones.isEmpty { p.phones = [ContactEntry(label: "Mobile")] }
        _draft = State(initialValue: p)
    }

    var body: some View {
        EditorSheet(title: "Edit Profile", canSave: true, onCancel: { dismiss() }, onSave: save) {
            ProfileAvatar(profile: draft, size: 28)
        } content: {
            if !store.contents.documents.isEmpty {
                Section {
                    HStack(spacing: 10 * zoom) {
                        Image(systemName: "wand.and.stars").foregroundStyle(.tint)
                        Text(fillMessage ?? "Fill empty fields from your Aadhaar, licence, PAN and other documents.")
                            .zFont(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Fill from Documents", action: fillFromDocuments).buttonStyle(.zCompact)
                    }
                }
            }

            Section {
                DocImageInput(slot: .photo, images: Binding(
                    get: { draft.photo.map { [$0] } ?? [] },
                    set: { draft.photo = $0.first { $0.slot == .photo } }))
                IconField(title: "Full Name", icon: "person", text: $draft.name)
                DocDateInput(title: "Date of Birth", icon: "gift", text: $draft.dob)
                LabeledContent {
                    ChipPicker(options: ["Male", "Female", "Transgender"], selected: draft.sex.isEmpty ? [] : [draft.sex]) {
                        draft.sex = draft.sex == $0 ? "" : $0
                    }
                } label: { RowLabel(title: "Sex", icon: "person.fill.questionmark") }
                LabeledContent {
                    ChipPicker(options: ["A+", "A−", "B+", "B−", "AB+", "AB−", "O+", "O−"],
                               selected: draft.bloodGroup.isEmpty ? [] : [draft.bloodGroup]) {
                        draft.bloodGroup = draft.bloodGroup == $0 ? "" : $0
                    }
                } label: { RowLabel(title: "Blood Group", icon: "drop") }
                IconField(title: "Father's Name", icon: "person.2", text: $draft.fatherName)
                IconField(title: "Mother's Name", icon: "person.2", text: $draft.motherName)
                IconField(title: "Nationality", icon: "flag", text: $draft.nationality, prompt: "Indian")
            } header: {
                SectionHeader(title: "Personal", icon: "person.text.rectangle")
            }

            Section {
                ForEach($draft.phones) { $entry in
                    ContactEntryInput(entry: $entry, icon: "phone", prompt: "+91 98765 43210", labels: Profile.phoneLabels) {
                        draft.phones.removeAll { $0.id == entry.id }
                    }
                }
                Button {
                    draft.phones.append(ContactEntry(label: "Mobile"))
                } label: { Label("Add Phone", systemImage: "plus.circle.fill") }
                .buttonStyle(.borderless)
            } header: {
                SectionHeader(title: "Phone Numbers", icon: "phone")
            }

            Section {
                ForEach($draft.emails) { $entry in
                    ContactEntryInput(entry: $entry, icon: "envelope", prompt: "name@example.com", labels: Profile.emailLabels) {
                        draft.emails.removeAll { $0.id == entry.id }
                    }
                }
                Button {
                    draft.emails.append(ContactEntry(label: "Personal"))
                } label: { Label("Add Email", systemImage: "plus.circle.fill") }
                .buttonStyle(.borderless)
            } header: {
                SectionHeader(title: "Emails", icon: "envelope")
            }

            Section {
                ForEach($draft.links) { $link in
                    ProfileLinkInput(link: $link) { draft.links.removeAll { $0.id == link.id } }
                }
                Menu {
                    ForEach(ProfileLinkKind.Group.allCases, id: \.self) { group in
                        Section(group.rawValue) {
                            ForEach(ProfileLinkKind.allCases.filter { $0.group == group }) { kind in
                                Button { draft.links.append(ProfileLink(kind: kind)) } label: {
                                    Label(kind.title, systemImage: kind.symbol)
                                }
                            }
                        }
                    }
                } label: { Label("Add Link", systemImage: "plus.circle.fill") }
                .menuStyle(.borderlessButton).fixedSize()
            } header: {
                SectionHeader(title: "Social & Research Links", icon: "link")
            } footer: {
                Text("Type a handle or ID (like @name or an ORCID iD) or paste the full link.")
                    .zFont(.caption).foregroundStyle(.secondary)
            }

            Section {
                IconField(title: "Address", icon: "house", text: $draft.address, multiline: true)
                IconField(title: "Notes", icon: "note.text", text: $draft.notes, multiline: true)
            }

            CustomFieldsEditor(fields: $draft.customFields)
        }
        .zSheetFrame(minWidth: 580, idealWidth: 660, minHeight: 560, idealHeight: 720)
    }

    private func fillFromDocuments() {
        var c = store.contents
        c.profile = draft
        // Ignore the empty placeholder rows when checking for an existing phone.
        c.profile.phones.removeAll { $0.value.isEmpty }
        let (filled, n) = c.profileFilledFromDocuments()
        if filled.phones.isEmpty { draft = filled; draft.phones = [ContactEntry(label: "Mobile")] } else { draft = filled }
        if draft.emails.isEmpty { draft.emails = [ContactEntry(label: "Personal")] }
        fillMessage = n == 0 ? "Nothing new found in your documents." : "Filled \(n) field\(n == 1 ? "" : "s") from your documents. Check them before saving."
    }

    private func save() {
        var p = draft
        func clean(_ list: [ContactEntry]) -> [ContactEntry] {
            list.map { ContactEntry(id: $0.id, label: $0.label.trimmingCharacters(in: .whitespaces),
                                    value: $0.value.trimmingCharacters(in: .whitespaces)) }
                .filter { !$0.value.isEmpty }
        }
        p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
        p.emails = clean(p.emails)
        p.phones = clean(p.phones)
        p.links = p.links.map { ProfileLink(id: $0.id, kind: $0.kind, value: $0.value.trimmingCharacters(in: .whitespacesAndNewlines),
                                           label: $0.label.trimmingCharacters(in: .whitespaces)) }
            .filter { !$0.value.isEmpty }
        p.address = p.address.trimmingCharacters(in: .whitespacesAndNewlines)
        p.customFields.carryHistory(from: original.customFields)
        p.updatedAt = Date()
        onSave(p)
        dismiss()
    }
}

private struct ContactEntryInput: View {
    @Binding var entry: ContactEntry
    let icon: String
    let prompt: String
    let labels: [String]
    let remove: () -> Void
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 8 * zoom) {
            Image(systemName: icon).zFont(.body).foregroundStyle(.secondary).zFrame(width: 18)
            HStack(spacing: 4 * zoom) {
                TextField("Label", text: $entry.label, prompt: Text("Label"))
                    .zFont(.body)
                    .zFrame(width: 90)
                SuggestionButton(title: "Label", text: $entry.label, suggestions: labels)
            }
            TextField(prompt, text: $entry.value, prompt: Text(prompt))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .foregroundStyle(.primary)
            Button(role: .destructive, action: remove) {
                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Remove")
        }
    }
}

private struct ProfileLinkInput: View {
    @Binding var link: ProfileLink
    let remove: () -> Void
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 8 * zoom) {
            Menu {
                ForEach(ProfileLinkKind.allCases) { kind in
                    Button { link.kind = kind } label: { Label(kind.title, systemImage: kind.symbol) }
                }
            } label: {
                Label(link.kind.title, systemImage: link.kind.symbol).zFont(.body)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Change the link type")
            if link.kind == .other || link.kind == .website {
                TextField("Label", text: $link.label, prompt: Text("Label")).zFont(.body).zFrame(width: 110)
            }
            TextField(link.kind.prompt, text: $link.value, prompt: Text(link.kind.prompt))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
            if let url = link.url, !link.value.isEmpty {
                Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.forward.circle") }
                    .buttonStyle(.borderless).help(url.absoluteString)
            }
            Button(role: .destructive, action: remove) {
                Image(systemName: "minus.circle.fill").foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Remove")
        }
    }
}
