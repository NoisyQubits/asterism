import AppKit
import SwiftUI

struct OtherItemsBrowser: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @State private var editing: OtherItem?
    @State private var filter: ItemKind?
    @State private var showImport = false
    @State private var showExport = false
    @State private var showAuthImport = false
    @State private var showAuthExport = false

    var body: some View {
        let items = store.contents.otherItems
            .filter { filter == nil || $0.kind == filter }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        CollectionBrowser(items: items, selection: $nav.selectedOther,
                          emptyTitle: filter == nil ? "No Passwords" : "No \(filter!.pluralTitle)",
                          emptyIcon: filter?.icon ?? "key",
                          searchText: { "\($0.title) \($0.username) \($0.url) \($0.category) \($0.tags.joined(separator: " "))" },
                          addTitle: "New \((filter ?? .pin).title)",
                          onAdd: { editing = OtherItem(kind: filter ?? .pin) },
                          addOptions: ItemKind.allCases.map { kind in
                              MenuAction(title: "New \(kind.title)", icon: kind.icon) { editing = OtherItem(kind: kind) }
                          } + [MenuAction(title: "Import Passwords…", icon: "square.and.arrow.down") { showImport = true },
                                 MenuAction(title: "Export Passwords…", icon: "square.and.arrow.up") { showExport = true },
                                 MenuAction(title: "Import Authenticator Codes…", icon: "lock.badge.clock") { showAuthImport = true },
                                 MenuAction(title: "Export Authenticator Codes…", icon: "qrcode") { showAuthExport = true },
                                 MenuAction(title: "Get Website Icons", icon: "arrow.down.circle") { SiteIconLoader.shared.run(store: store) }]) {
            ZSegmented(selection: $filter, options: [(ItemKind?.none, "All", nil)]
                       + ItemKind.allCases.map { (Optional($0), $0.shortPlural, nil) })
        } row: { item in
            ItemRow(title: item.title, subtitle: item.subtitle.isEmpty ? item.host : item.subtitle) {
                EntryIcon(target: .other(item.id), size: 30) { IconTile(symbol: item.kind.icon, color: item.kind.color, size: 30) }
                    .overlay(alignment: .bottomTrailing) {
                        if !item.passkeyLocation.isEmpty {
                            Image(systemName: "person.badge.key.fill")
                                .zFont(size: 9, weight: .bold)
                                .foregroundStyle(.white)
                                .padding(2)
                                .background(.green, in: Circle())
                                .offset(x: 4, y: 4)
                        }
                    }
            }
        } detail: { item in
            OtherItemDetailView(item: item, onEdit: { editing = item }).environment(\.usageTarget, .other(item.id))
        }
        .sheet(item: $editing) { item in
            OtherItemEditorView(original: item, isNew: !store.contents.otherItems.contains { $0.id == item.id }) { saved in
                store.upsertOtherItem(saved)
                nav.selectedOther = saved.id
            }
        }
        .sheet(isPresented: $showImport) { PasswordImportSheet() }
        .sheet(isPresented: $showExport) { PasswordExportSheet() }
        .sheet(isPresented: $showAuthImport) { AuthenticatorImportSheet() }
        .sheet(isPresented: $showAuthExport) { OTPExportSheet() }
    }
}

struct OtherItemDetailView: View {
    @EnvironmentObject private var store: VaultStore
    let item: OtherItem
    let onEdit: () -> Void
    @State private var confirmDelete = false

    private var website: URL? {
        guard let url = URL(string: item.url), let scheme = url.scheme, scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    var body: some View {
        VStack(spacing: 0) {
        DetailActionBar(quick: QuickCopy.list(
            QuickCopy(item.kind.usernameLabel, icon: item.kind == .apiKey ? "number" : "person.crop.circle", value: item.username),
            QuickCopy(item.kind.passwordLabel, icon: "key", risk: item.kind == .apiKey ? .high : .standard, value: item.password.value),
            QuickCopy("PIN", icon: "circle.grid.3x3", risk: .high, value: item.pin.value),
            TOTP(item.totp.value).map { totp in QuickCopy("Code", icon: "lock.badge.clock", risk: .standard) { totp.code() } },
            QuickCopy.nextBackupCode(item)
        ), website: website, onEdit: onEdit, menu: [
            MenuAction(title: "Delete…", icon: "trash", destructive: true) { confirmDelete = true },
        ])
        Form {
            Section {
                DetailHero(title: item.title,
                           subtitle: [item.kind.title, item.category].filter { !$0.isEmpty }.joined(separator: " · "),
                           tags: item.tags, updatedAt: item.updatedAt) {
                    EntryIcon(target: .other(item.id), size: 64) { IconTile(symbol: item.kind.icon, color: item.kind.color, size: 64) }
                        .siteIconEditing(.other(item.id))
                }
                FieldRow(label: item.kind == .apiKey ? "Console" : "Website", value: item.url, icon: "globe", isURL: true)
                FieldRow(label: item.kind.usernameLabel, value: item.username,
                         icon: item.kind == .apiKey ? "number" : "person.crop.circle", monospaced: true)
                SecretRow(label: item.kind.passwordLabel, secret: item.password, icon: "key",
                          risk: item.kind == .apiKey ? .high : .standard)
                if let date = DocDate.parse(item.replaceBy) {
                    let status = ExpiryStatus(date) ?? .valid
                    LabeledContent {
                        Text(status == .expired ? "Overdue · \(DocDate.format(date))" : "\(DocDate.format(date)) · \(DocDate.relative(date))")
                            .foregroundStyle(status == .valid ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange))
                    } label: { RowLabel(title: "Replace By", icon: "calendar.badge.exclamationmark") }
                }
                SecretRow(label: "PIN", secret: item.pin, icon: "circle.grid.3x3", risk: .high)
                if let totp = TOTP(item.totp.value) { TOTPRow(totp: totp) }
                SecretRow(label: "Recovery Info", secret: item.recoveryInfo, icon: "lifepreserver", risk: .high)
            }

            if !item.backupCodes.isEmpty {
                BackupCodesSection(item: item)
            }

            if !item.passkeyLocation.isEmpty {
                Section {
                    LabeledContent {
                        Text(item.passkeyLocation)
                    } label: {
                        RowLabel(title: "Passkey", icon: "person.badge.key")
                    }
                } footer: {
                    Text("The passkey itself stays in \(item.passkeyLocation), which handles signing in.")
                        .zFont(.caption).foregroundStyle(.secondary)
                }
            }

            if !item.customFields.isEmpty {
                Section {
                    ForEach(item.customFields) { CustomFieldRow(field: $0) }
                } header: {
                    SectionHeader(title: "Custom Fields", icon: "list.bullet.rectangle")
                }
            }
            if !item.notes.isEmpty {
                Section {
                    Text(item.notes).textSelection(.enabled).foregroundStyle(.secondary)
                } header: {
                    SectionHeader(title: "Notes", icon: "note.text")
                }
            }
        }
        .formStyle(.panel)
        }
        .confirmationDialog("Delete \(item.title)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { store.deleteOtherItem(item.id) }
        } message: {
            Text("Older encrypted backups still contain this item.")
        }
    }
}

struct TOTPRow: View {
    @Environment(\.themeAccent) private var accent
    let totp: TOTP

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = totp.code(at: context.date)
            let remaining = totp.secondsRemaining(at: context.date)
            LabeledContent {
                HStack(spacing: 8) {
                    Text(code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code)
                        .zFont(.body, weight: .semibold, design: .monospaced)
                        .foregroundStyle(.primary)
                        .privacySensitive()
                    Gauge(value: Double(remaining), in: 0...Double(totp.period)) { EmptyView() }
                        .gaugeStyle(.accessoryCircularCapacity)
                        .tint(remaining <= 5 ? .red : accent)
                        .scaleEffect(0.4)
                        .frame(width: 20, height: 20)
                        .help("\(remaining)s left")
                    CopyButton(sensitive: true, field: "Code", kind: .code) { totp.code() }
                }
            } label: {
                RowLabel(title: "Verification Code", icon: "lock.badge.clock")
            }
        }
    }
}

struct OtherItemEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let original: OtherItem
    let isNew: Bool
    let onSave: (OtherItem) -> Void
    @State private var draft: OtherItem
    @State private var tagsText: String
    @State private var showMore: Bool

    init(original: OtherItem, isNew: Bool, onSave: @escaping (OtherItem) -> Void) {
        self.original = original
        self.isNew = isNew
        self.onSave = onSave
        _draft = State(initialValue: original)
        _tagsText = State(initialValue: original.tags.joined(separator: ", "))
        let hasExtras = !original.recoveryInfo.value.isEmpty || !original.totp.value.isEmpty
            || !original.passkeyLocation.isEmpty || !original.customFields.isEmpty || !original.tags.isEmpty
        _showMore = State(initialValue: original.kind == .other || hasExtras)
    }

    var body: some View {
        EditorSheet(title: isNew ? "New \(draft.kind.title)" : "Edit \(original.title)",
                    canSave: !draft.title.trimmingCharacters(in: .whitespaces).isEmpty,
                    onCancel: { dismiss() }, onSave: save) {
            IconTile(symbol: draft.kind.icon, color: draft.kind.color)
        } content: {
            Section {
                ZSegmented(selection: $draft.kind, options: ItemKind.allCases.map { ($0, $0.title, $0.icon) })
                IconField(title: titleLabel, icon: "textformat", text: $draft.title, prompt: titlePrompt)
            }

            Section {
                switch draft.kind {
                case .pin:
                    SecretInput(label: "PIN", secret: $draft.pin, icon: "circle.grid.3x3", risk: .high)
                case .app:
                    IconField(title: "Login ID", icon: "person.crop.circle", text: $draft.username, prompt: "phone or email")
                    SecretInput(label: "PIN", secret: $draft.pin, icon: "circle.grid.3x3", risk: .high)
                    SecretInput(label: "Password", secret: $draft.password, icon: "key", generator: true)
                case .website:
                    IconField(title: "Website", icon: "globe", text: $draft.url, prompt: "example.com")
                    IconField(title: "User Name", icon: "person.crop.circle", text: $draft.username)
                    SecretInput(label: "Password", secret: $draft.password, icon: "key", generator: true)
                case .apiKey:
                    IconField(title: "Console", icon: "globe", text: $draft.url, prompt: "console.aws.amazon.com")
                    IconField(title: "Key ID", icon: "number", text: $draft.username, prompt: "Access key ID or key name")
                    SecretInput(label: "Secret Key", secret: $draft.password, icon: "key", risk: .high, multiline: true)
                    IconField(title: "Replace By", icon: "calendar.badge.exclamationmark", text: $draft.replaceBy, prompt: "DD/MM/YYYY")
                    if !draft.replaceBy.isEmpty && DocDate.parse(draft.replaceBy) == nil {
                        Text("Use DD/MM/YYYY, for example 31/03/2027.").zFont(.caption).foregroundStyle(.orange)
                    }
                case .other:
                    IconField(title: "Website", icon: "globe", text: $draft.url, prompt: "example.com")
                    IconField(title: "User Name", icon: "person.crop.circle", text: $draft.username)
                    SecretInput(label: "Password", secret: $draft.password, icon: "key", generator: true)
                    SecretInput(label: "PIN", secret: $draft.pin, icon: "circle.grid.3x3", risk: .high)
                }
                IconField(title: "Notes", icon: "note.text", text: $draft.notes, multiline: true)
            }

            if (draft.kind != .pin && draft.kind != .apiKey) || !draft.backupCodes.isEmpty {
                BackupCodesEditor(codes: $draft.backupCodes)
            }

            Section {
                Button {
                    withAnimation(.snappy) { showMore.toggle() }
                } label: {
                    HStack {
                        RowLabel(title: "More Options", icon: "slider.horizontal.3")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .zFont(.caption, weight: .semibold)
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(showMore ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if showMore {
                Section {
                  LabeledContent {
                      HStack {
                          TextField("Category", text: $draft.category).labelsHidden()
                              .multilineTextAlignment(.trailing).foregroundStyle(.primary)
                          SuggestionButton(title: "Category", text: $draft.category, suggestions: OtherItem.suggestedCategories)
                      }
                  } label: {
                      RowLabel(title: "Category", icon: "folder")
                  }
                  IconField(title: "Tags", icon: "tag", text: $tagsText, prompt: "comma separated")
                  if draft.kind == .pin || draft.kind == .app {
                      IconField(title: "Website", icon: "globe", text: $draft.url, prompt: "example.com")
                  }
                  if draft.kind == .pin {
                      IconField(title: "User Name", icon: "person.crop.circle", text: $draft.username)
                      SecretInput(label: "Password", secret: $draft.password, icon: "key", generator: true)
                  }
                  if draft.kind == .website {
                      SecretInput(label: "PIN", secret: $draft.pin, icon: "circle.grid.3x3", risk: .high)
                  }
                  SecretInput(label: "Recovery Info", secret: $draft.recoveryInfo, icon: "lifepreserver", risk: .high, multiline: true)
                  SecretInput(label: "2FA Secret", secret: $draft.totp, icon: "lock.badge.clock", risk: .high, allowHistory: false)
                  if !draft.totp.value.isEmpty && TOTP(draft.totp.value) == nil {
                      Text("Not a valid otpauth:// link or base32 secret.").zFont(.caption).foregroundStyle(.red)
                  }
                  PickerRow(title: "Passkey", icon: "person.badge.key", selection: $draft.passkeyLocation,
                            options: [("", "None")] + OtherItem.passkeyLocations.map { ($0, $0) })
                }
            }

            if showMore || !draft.customFields.isEmpty {
                CustomFieldsEditor(fields: $draft.customFields)
            }
        }
        .zSheetFrame(minWidth: 560, idealWidth: 620, minHeight: 480, idealHeight: 620)
    }

    private var titleLabel: String {
        switch draft.kind {
        case .app: return "App Name"
        case .pin: return "Used For"
        default: return "Title"
        }
    }

    private var titlePrompt: String {
        switch draft.kind {
        case .app: return "CRED"
        case .pin: return "DigiLocker, SIM, locker"
        case .website: return "Amazon"
        case .apiKey: return "AWS · deploy key, GitHub token, SSH key"
        case .other: return "DigiLocker"
        }
    }

    private func save() {
        var item = draft
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let url = item.url.trimmingCharacters(in: .whitespaces)
        if !url.isEmpty && !url.contains("://") && url.contains(".") { item.url = "https://" + url }
        item.carryHistory(from: original)
        item.updatedAt = Date()
        onSave(item)
        dismiss()
    }
}

