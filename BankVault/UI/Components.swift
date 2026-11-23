import SwiftUI

// MARK: - Icons

/// System Settings–style glyph on a colored, continuous-corner tile.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 28

    @Environment(\.uiScale) private var zoom

    var body: some View {
        let s = size * zoom
        Image(systemName: symbol)
            .font(.system(size: s * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: s, height: s)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: s * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Initials on a colored tile, so we don't need to fetch or bundle bank logos.
struct InitialsBadge: View {
    let name: String
    var size: CGFloat = 28

    @Environment(\.uiScale) private var zoom

    var body: some View {
        let s = size * zoom
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: s * 0.38, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: s, height: s)
            .background(Self.color(for: name).gradient, in: RoundedRectangle(cornerRadius: s * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }

    static func color(for name: String) -> Color {
        let palette: [Color] = [.blue, .indigo, .purple, .pink, .red, .orange, .teal, .green, .mint, .cyan, .brown]
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[hash % palette.count]
    }
}

extension ItemKind {
    /// Short plural for filter switches.
    var shortPlural: String {
        switch self {
        case .website: return "Sites"
        case .app: return "Apps"
        case .pin: return "PINs"
        case .apiKey: return "Keys"
        case .other: return "Other"
        }
    }

    var color: Color {
        switch self {
        case .website: return .blue
        case .app: return .indigo
        case .pin: return .orange
        case .apiKey: return .teal
        case .other: return .gray
        }
    }
}

extension CardKind {
    var color: Color { self == .debit ? .orange : .purple }
    var shortTitle: String { self == .debit ? "Debit" : "Credit" }
    var pluralTitle: String { title + "s" }
}

struct CardTile: View {
    let network: String
    var size: CGFloat = 28
    @Environment(\.uiScale) private var zoom

    var body: some View {
        let s = size * zoom
        Image(systemName: "creditcard.fill")
            .font(.system(size: s * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: s, height: s)
            .background(CardFace.gradient(for: network), in: RoundedRectangle(cornerRadius: s * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Rows

struct RowLabel: View {
    let title: String
    let icon: String

    var body: some View {
        Label {
            Text(title).zFont(.body).foregroundStyle(.primary)
        } icon: {
            Image(systemName: icon)
                .zFont(.body)
                .foregroundStyle(.secondary)
                .zFrame(width: 18)
        }
    }
}

/// List row used in browsers, search and recent lists.
struct ItemRow<Icon: View>: View {
    let title: String
    var subtitle = ""
    var trailing = ""
    var chevron = false
    @ViewBuilder let icon: Icon
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 10 * zoom) {
            icon
            VStack(alignment: .leading, spacing: 2 * zoom) {
                Text(title).zFont(.body).foregroundStyle(.primary).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if !trailing.isEmpty {
                Text(trailing).zFont(.caption, monospacedDigit: true).foregroundStyle(.tertiary)
            }
            if chevron {
                Image(systemName: "chevron.right").zFont(.caption, weight: .semibold).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

struct FieldRow: View {
    let label: String
    let value: String
    var icon = "text.alignleft"
    var copyable = true
    var monospaced = false
    var isURL = false
    @State private var hovering = false

    var body: some View {
        if !value.isEmpty {
            LabeledContent {
                HStack(spacing: 6) {
                    valueView
                    if copyable {
                        CopyButton(sensitive: false, field: label) { value }.opacity(hovering ? 1 : 0)
                    } else {
                        Color.clear.zFrame(width: 18, height: 1)   // keep values aligned with copyable rows
                    }
                }
            } label: {
                RowLabel(title: label, icon: icon)
            }
            .onHover { hovering = $0 }
        }
    }

    @ViewBuilder private var valueView: some View {
        if isURL, let url = URL(string: value), let scheme = url.scheme, scheme == "https" || scheme == "http" {
            Link(url.host() ?? value, destination: url).foregroundStyle(.tint).lineLimit(1).truncationMode(.middle).help(value)
        } else {
            Text(value)
                .zFont(.body, design: monospaced ? .monospaced : nil)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// The entry a detail page shows, so copy buttons inside it can record what was copied.
private struct UsageTargetKey: EnvironmentKey { static let defaultValue: VaultTarget? = nil }
extension EnvironmentValues {
    var usageTarget: VaultTarget? {
        get { self[UsageTargetKey.self] }
        set { self[UsageTargetKey.self] = newValue }
    }
}

@MainActor
enum UsageRecorder {
    static func record(_ target: VaultTarget?, field: String?, sensitive: Bool, kind: UsageKind? = nil) {
        guard let target, let field, !field.isEmpty else { return }
        VaultStore.current?.recordUse(target, field: field, kind: kind ?? UsageKind.infer(field: field, sensitive: sensitive))
    }
}

struct CopyButton: View {
    var sensitive: Bool
    var authorize: (() async -> Bool)? = nil
    /// Field name for usage tracking; nil copies aren't counted (e.g. old values from history).
    var field: String? = nil
    var kind: UsageKind? = nil
    let value: () -> String
    @Environment(\.usageTarget) private var target
    @State private var copied = false

    var body: some View {
        Button {
            Task {
                if let authorize, !(await authorize()) { return }
                ClipboardGuard.shared.copy(value(), sensitive: sensitive)
                ToastCenter.shared.copied("Copied", sensitive: sensitive)
                UsageRecorder.record(target, field: field, sensitive: sensitive, kind: kind)
                copied = true
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .zFrame(width: 18)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .help(sensitive ? "Copy. Clipboard clears automatically." : "Copy")
        .accessibilityLabel("Copy")
    }
}

// MARK: - Secrets

enum MaskStyle {
    case dots, cardNumber
    /// Dots plus the last four characters, for document numbers.
    case tail
}

struct SecretRow: View {
    @EnvironmentObject private var store: VaultStore
    let label: String
    let secret: SecretValue
    var icon = "key"
    var risk: SecretRisk = .standard
    var style: MaskStyle = .dots

    @State private var revealed = false
    @State private var showingHistory = false
    @State private var hovering = false

    var body: some View {
        if !secret.value.isEmpty || !secret.history.isEmpty {
            LabeledContent {
                HStack(spacing: 8) {
                    valueView
                    if !secret.history.isEmpty {
                        Button {
                            Task {
                                if await store.authorizeReveal(risk: .high, reason: "view previous values of \(label)") {
                                    showingHistory = true
                                }
                            }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                        }
                        .help("Previous values (\(secret.history.count))")
                        .popover(isPresented: $showingHistory, arrowEdge: .bottom) {
                            SecretHistoryPopover(label: label, history: secret.history)
                        }
                    }
                    if !secret.value.isEmpty {
                        Button {
                            if revealed { revealed = false; return }
                            Task { revealed = await store.authorizeReveal(risk: risk, reason: "reveal \(label)") }
                        } label: {
                            Image(systemName: revealed ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                                .zFrame(width: 18)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .help(revealed ? "Hide" : "Reveal")
                        .accessibilityLabel(revealed ? "Hide \(label)" : "Reveal \(label)")
                        CopyButton(sensitive: true,
                                   authorize: { await store.authorizeReveal(risk: risk, reason: "copy \(label)") },
                                   field: label) { secret.value }
                            .opacity(hovering ? 1 : 0)
                    }
                }
                .buttonStyle(.borderless)
            } label: {
                RowLabel(title: label, icon: icon)
            }
            .onHover { hovering = $0 }
            .task(id: revealed) {
                guard revealed else { return }
                try? await Task.sleep(for: .seconds(30))
                revealed = false
            }
        }
    }

    @ViewBuilder private var valueView: some View {
        if secret.value.isEmpty {
            Text("Not set").foregroundStyle(.tertiary)
        } else if revealed {
            Text(style == .cardNumber ? Self.groupCardNumber(secret.value) : secret.value)
                .zFont(.body, design: .monospaced)
                .textSelection(.enabled)
                .privacySensitive()
        } else {
            Text(masked)
                .zFont(.body, design: .monospaced)
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(label), hidden")
        }
    }

    private var masked: String {
        switch style {
        case .dots: return "••••••••"
        case .cardNumber:
            let last4 = String(secret.value.filter(\.isNumber).suffix(4))
            return "•••• \(last4)"
        case .tail:
            return "•••• \(secret.value.filter { $0.isLetter || $0.isNumber }.suffix(4))"
        }
    }

    static func groupCardNumber(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 12 else { return raw }
        return stride(from: 0, to: digits.count, by: 4).map { i -> String in
            let start = digits.index(digits.startIndex, offsetBy: i)
            let end = digits.index(start, offsetBy: min(4, digits.count - i))
            return String(digits[start..<end])
        }.joined(separator: " ")
    }
}

struct SecretHistoryPopover: View {
    let label: String
    let history: [SecretHistoryEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Previous \(label)", systemImage: "clock.arrow.circlepath").zFont(.headline)
            ForEach(history) { entry in
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.value).zFont(.body, design: .monospaced).textSelection(.enabled).privacySensitive()
                    Spacer(minLength: 16)
                    Text("until \(entry.recordedAt.formatted(date: .abbreviated, time: .omitted))")
                        .foregroundStyle(.secondary).zFont(.caption)
                    CopyButton(sensitive: true) { entry.value }
                }
            }
            Text("Edit the item to delete history.").zFont(.caption).foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(minWidth: 320)
    }
}

extension CustomFieldType {
    var icon: String {
        switch self {
        case .text: return "textformat"
        case .secret: return "key"
        case .date: return "calendar"
        case .url: return "link"
        case .multiline: return "note.text"
        }
    }
}

struct CustomFieldRow: View {
    let field: CustomField

    var body: some View {
        let label = field.label.isEmpty ? field.type.title : field.label
        switch field.type {
        case .secret: SecretRow(label: label, secret: field.value, icon: field.type.icon)
        case .url: FieldRow(label: label, value: field.value.value, icon: field.type.icon, isURL: true)
        case .multiline:
            if !field.value.value.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    RowLabel(title: label, icon: field.type.icon)
                    Text(field.value.value).textSelection(.enabled).foregroundStyle(.secondary)
                }
            }
        case .text, .date: FieldRow(label: label, value: field.value.value, icon: field.type.icon)
        }
    }
}

struct TagChips: View {
    let tags: [String]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Text(tag)
                    .zFont(.caption, weight: .medium)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
        }
    }
}

// MARK: - Detail page scaffolding

/// Centered header at the top of a detail page (icon, title, subtitle), like Apple's Passwords app.
struct DetailHero<Icon: View>: View {
    let title: String
    var subtitle = ""
    var tags: [String] = []
    var updatedAt: Date?
    @ViewBuilder let icon: Icon

    var body: some View {
        VStack(spacing: 6) {
            icon.padding(.bottom, 4)
            Text(title).zFont(.title2, weight: .semibold).multilineTextAlignment(.center)
            if !subtitle.isEmpty { Text(subtitle).foregroundStyle(.secondary) }
            if !tags.isEmpty { TagChips(tags: tags).padding(.top, 2) }
            if let updatedAt {
                Text("Updated \(updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .zFont(.caption).foregroundStyle(.tertiary).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }
}

struct SectionHeader: View {
    let title: String
    let icon: String
    var body: some View {
        Label(title, systemImage: icon)
            .zFont(.callout, weight: .semibold)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Editing

struct IconField: View {
    let title: String
    let icon: String
    @Binding var text: String
    var prompt: String?
    var multiline = false

    var body: some View {
        if multiline {
            VStack(alignment: .leading, spacing: 6) {
                RowLabel(title: title, icon: icon)
                TextField(title, text: $text, prompt: Text(prompt ?? "Add \(title.lowercased())"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(2...8)
                    .foregroundStyle(.primary)
            }
        } else {
            LabeledContent {
                TextField(title, text: $text, prompt: Text(prompt ?? title))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .foregroundStyle(.primary)
            } label: {
                RowLabel(title: title, icon: icon)
            }
        }
    }
}

struct SecretInput: View {
    @EnvironmentObject private var store: VaultStore
    let label: String
    @Binding var secret: SecretValue
    var icon = "key"
    var risk: SecretRisk = .standard
    var allowHistory = true
    var multiline = false
    /// Shows a wand that fills the field from the password generator.
    var generator = false

    @State private var visible = false
    @State private var confirmClear = false

    var body: some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    Group {
                        if visible {
                            TextField(label, text: $secret.value, axis: multiline ? .vertical : .horizontal)
                                .zFont(.body, design: .monospaced)
                                .autocorrectionDisabled()
                        } else {
                            SecureField(label, text: $secret.value, prompt: Text("Not set"))
                        }
                    }
                    .labelsHidden()
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.trailing)

                    Button {
                        if visible || secret.value.isEmpty { visible.toggle(); return }
                        Task { visible = await store.authorizeReveal(risk: risk, reason: "show \(label)") }
                    } label: {
                        Image(systemName: visible ? "eye.slash" : "eye").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(visible ? "Hide" : "Show")

                    if generator {
                        GeneratePasswordButton { value in
                            secret.value = value
                            visible = true
                        }
                    }

                    if allowHistory {
                        Button {
                            secret.keepHistory.toggle()
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(secret.keepHistory ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        }
                        .buttonStyle(.borderless)
                        .help(secret.keepHistory ? "Keeping previous values. Click to stop." : "Keep previous values when this changes")
                    }
                }
                if !secret.history.isEmpty {
                    Button("Delete \(secret.history.count) previous value\(secret.history.count == 1 ? "" : "s")…") {
                        confirmClear = true
                    }
                    .buttonStyle(.link)
                    .zFont(.caption)
                    .confirmationDialog("Delete history for \(label)?", isPresented: $confirmClear) {
                        Button("Delete", role: .destructive) { secret.history.removeAll() }
                    } message: {
                        Text("Takes effect when you save. Older encrypted backups may still contain these values.")
                    }
                }
            }
        } label: {
            RowLabel(title: label, icon: icon)
        }
    }
}

struct CustomFieldsEditor: View {
    @Binding var fields: [CustomField]

    var body: some View {
        Section {
            ForEach(fields) { field in
                CustomFieldEditor(field: elementBinding($fields, field)) {
                    fields.removeAll { $0.id == field.id }
                }
            }
            Button {
                fields.append(CustomField())
            } label: { Label("Add Custom Field", systemImage: "plus.circle.fill") }
            .buttonStyle(.borderless)
        } header: {
            SectionHeader(title: "Custom Fields", icon: "list.bullet.rectangle")
        }
    }
}

private struct CustomFieldEditor: View {
    @Binding var field: CustomField
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: field.type.icon).foregroundStyle(.secondary).zFrame(width: 18)
                TextField("Label", text: $field.label).labelsHidden()
                ZMenuPicker(title: "Type", selection: $field.type,
                            options: CustomFieldType.allCases.map { ($0, $0.title) })
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help("Remove field")
            }
            switch field.type {
            case .secret:
                SecretInput(label: field.label.isEmpty ? "Value" : field.label, secret: $field.value)
            case .multiline:
                TextField("Value", text: $field.value.value, axis: .vertical).lineLimit(2...8)
            case .date:
                DatePicker("Date", selection: dateBinding, displayedComponents: .date)
            case .url:
                TextField("https://…", text: $field.value.value).autocorrectionDisabled()
            case .text:
                TextField("Value", text: $field.value.value)
            }
        }
        .padding(.vertical, 4)
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private var dateBinding: Binding<Date> {
        Binding(
            get: { Self.dateFormat.date(from: field.value.value) ?? Date() },
            set: { field.value.value = Self.dateFormat.string(from: $0) }
        )
    }
}

/// Binding to an element of an array by identity. Safe against removals while a row is on screen.
func elementBinding<T: Identifiable>(_ array: Binding<[T]>, _ element: T) -> Binding<T> {
    Binding(
        get: { array.wrappedValue.first { $0.id == element.id } ?? element },
        set: { newValue in
            if let i = array.wrappedValue.firstIndex(where: { $0.id == element.id }) {
                array.wrappedValue[i] = newValue
            }
        }
    )
}

/// Sheet chrome: icon + title on top, Cancel / Save at the bottom.
struct EditorSheet<Icon: View, Content: View>: View {
    let title: String
    let canSave: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    @ViewBuilder let icon: Icon
    @ViewBuilder let content: Content
    @Environment(\.uiScale) private var zoom

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10 * zoom) {
                icon
                Text(title).zFont(.headline)
                Spacer()
            }
            .padding(.horizontal, 24 * zoom)
            .padding(.top, 18 * zoom)
            .padding(.bottom, 2 * zoom)

            Form { content }
                .formStyle(.panel)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel).buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
                Button("Save", action: onSave)
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.zProminent)
                    .disabled(!canSave)
            }
            .padding(.horizontal, 24 * zoom)
            .padding(.vertical, 14 * zoom)
        }
    }
}

/// Row with a red remove button, used at the end of repeatable editor sections.
struct RemoveRow: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(role: .destructive, action: action) {
            Label(title, systemImage: "minus.circle.fill")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.red)
    }
}

