import AppKit
import SwiftUI

// In-content action bars for lists and detail pages. The window toolbar squeezes its items when the
// list and the detail live in one split-view column, so actions are drawn here instead.

struct MenuAction: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    var destructive = false
    let action: () -> Void
}

// MARK: - Toast

@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct Toast: Equatable {
        let id = UUID()
        let text: String
        let icon: String
    }

    @Published private(set) var toast: Toast?

    func show(_ text: String, icon: String = "checkmark.circle.fill") {
        let toast = Toast(text: text, icon: icon)
        withAnimation(.snappy(duration: 0.25)) { self.toast = toast }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if self.toast == toast { withAnimation(.easeOut(duration: 0.3)) { self.toast = nil } }
        }
    }

    /// Feedback after something lands on the clipboard.
    func copied(_ what: String, sensitive: Bool) {
        let seconds = UserDefaults.standard.integer(forKey: SettingsKey.clipboardClearSeconds)
        let text = what == "Copied" ? what : "\(what) copied"
        show(sensitive && seconds > 0 ? "\(text) · clears in \(seconds)s" : text, icon: "doc.on.doc.fill")
    }
}

struct ToastOverlay: View {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.uiScale) private var zoom

    var body: some View {
        if let toast = center.toast {
            Label(toast.text, systemImage: toast.icon)
                .zFont(.callout, weight: .medium)
                .padding(.horizontal, 14 * zoom)
                .padding(.vertical, 8 * zoom)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.panelStroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                .padding(.bottom, 20 * zoom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Quick copy

/// A field that can be copied straight from the detail page's action bar.
struct QuickCopy: Identifiable {
    var id: String { title }
    let title: String
    let icon: String
    let value: () -> String
    /// `nil` for plain fields; secrets go through Touch ID step-up as configured.
    var risk: SecretRisk?
    /// Runs after a successful copy (e.g. marks a backup code as used).
    var onCopied: (@MainActor (VaultStore) -> Void)?
    /// The entry this field belongs to, for usage tracking.
    var target: VaultTarget?
    /// Name recorded for usage tracking when it differs from the title.
    var usageField: String?

    @MainActor
    func perform(_ store: VaultStore, target fallback: VaultTarget? = nil) async {
        if let risk, !(await store.authorizeReveal(risk: risk, reason: "copy \(title)")) { return }
        ClipboardGuard.shared.copy(value(), sensitive: risk != nil)
        ToastCenter.shared.copied(title, sensitive: risk != nil)
        if let t = target ?? fallback {
            let field = usageField ?? title
            store.recordUse(t, field: field, kind: UsageKind.infer(field: field, sensitive: risk != nil))
        }
        onCopied?(store)
    }

    func tracked(_ target: VaultTarget, as field: String? = nil) -> QuickCopy {
        var c = self; c.target = target; if let field { c.usageField = field }; return c
    }

    /// Copies the item's next unused backup code and marks it used.
    @MainActor
    static func nextBackupCode(_ item: OtherItem) -> QuickCopy? {
        guard let next = item.unusedBackupCodes.first else { return nil }
        var copy = QuickCopy("Backup Code", icon: "list.number", risk: .high, value: next.code).tracked(.other(item.id))
        copy.onCopied = { store in
            guard var current = store.contents.otherItems.first(where: { $0.id == item.id }),
                  current.takeNextBackupCode() == next.code else { return }
            store.upsertOtherItem(current)
            let left = current.unusedBackupCodes.count
            ToastCenter.shared.show("Backup code copied and marked used · \(left) left",
                                    icon: left <= 2 ? "exclamationmark.triangle.fill" : "doc.on.doc.fill")
        }
        return copy
    }

    /// Keeps only fields that have a value.
    init(_ title: String, icon: String, risk: SecretRisk? = nil, value: @escaping @autoclosure () -> String) {
        self.title = title
        self.icon = icon
        self.risk = risk
        self.value = value
    }

    init(_ title: String, icon: String, risk: SecretRisk? = nil, compute: @escaping () -> String) {
        self.title = title
        self.icon = icon
        self.risk = risk
        self.value = compute
    }

    static func list(_ items: QuickCopy?...) -> [QuickCopy] {
        items.compactMap { $0 }.filter { !$0.value().trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

// MARK: - Detail action bar

struct DetailActionBar: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.usageTarget) private var usageTarget
    @Environment(\.uiScale) private var zoom
    let quick: [QuickCopy]
    var website: URL?
    let onEdit: () -> Void
    var menu: [MenuAction] = []

    var body: some View {
        HStack(spacing: 8 * zoom) {
            // Show as many titled copy buttons as fit; everything stays reachable from the menu and ⌘1–⌘4.
            ViewThatFits(in: .horizontal) {
                ForEach((0...min(quick.count, 3)).reversed(), id: \.self) { n in
                    copyButtons(Array(quick.prefix(n)))
                }
            }
            Spacer(minLength: 8 * zoom)
            Button(action: onEdit) {
                Label("Edit", systemImage: "pencil")
            }
            .buttonStyle(.zCompact)
            .keyboardShortcut("e", modifiers: .command)
            .help("Edit (⌘E)")
            moreMenu
        }
        .padding(.horizontal, 20 * zoom)
        .padding(.vertical, 10 * zoom)
        .overlay(alignment: .bottom) { Divider() }
        .background { shortcuts }
    }

    private func copyButtons(_ fields: [QuickCopy]) -> some View {
        HStack(spacing: 6 * zoom) {
            if !fields.isEmpty {
                Text("Copy").zFont(.callout, weight: .medium).foregroundStyle(.tertiary).padding(.trailing, 2 * zoom)
            }
            ForEach(fields) { field in
                Button {
                    Task { await field.perform(store, target: usageTarget) }
                } label: {
                    Label(field.title, systemImage: field.icon)
                }
                .buttonStyle(.zCompact)
                .help("Copy \(field.title) (\(shortcutText(for: field)))")
            }
        }
        .fixedSize()
    }

    private var moreMenu: some View {
        Menu {
            if !quick.isEmpty {
                Section("Copy") {
                    ForEach(Array(quick.enumerated()), id: \.element.id) { index, field in
                        Button {
                            Task { await field.perform(store, target: usageTarget) }
                        } label: {
                            Label(index < 4 ? "\(field.title)    ⌘\(index + 1)" : field.title, systemImage: field.icon)
                        }
                    }
                }
            }
            if let website {
                Button { NSWorkspace.shared.open(website) } label: {
                    Label("Open \(website.host() ?? "Website")    ⌘O", systemImage: "arrow.up.forward.app")
                }
            }
            if !menu.isEmpty {
                Divider()
                ForEach(menu) { item in
                    Button(role: item.destructive ? .destructive : nil, action: item.action) {
                        Label(item.title, systemImage: item.icon)
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .nativeMenuItems()
        .zFrame(width: 30, height: 28)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous).strokeBorder(Color.panelStroke, lineWidth: 1))
        .help("Copy, open and more")
    }

    /// Invisible buttons that carry the keyboard shortcuts.
    private var shortcuts: some View {
        ZStack {
            ForEach(Array(quick.prefix(4).enumerated()), id: \.element.id) { index, field in
                Button("") { Task { await field.perform(store, target: usageTarget) } }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            if let website {
                Button("") { NSWorkspace.shared.open(website) }
                    .keyboardShortcut("o", modifiers: .command)
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func shortcutText(for field: QuickCopy) -> String {
        guard let i = quick.firstIndex(where: { $0.id == field.id }), i < 4 else { return "" }
        return "⌘\(i + 1)"
    }
}

// MARK: - Browser

/// List + detail browser shared by banks, cards and passwords. The list has its own filter field,
/// an add button (⌘N) and an optional accessory such as a type switch.
struct CollectionBrowser<Item: Identifiable, Accessory: View, Row: View, Detail: View>: View where Item.ID == UUID {
    let items: [Item]
    @Binding var selection: UUID?
    let emptyTitle: String
    let emptyIcon: String
    let searchText: (Item) -> String
    let addTitle: String
    let onAdd: () -> Void
    var addOptions: [MenuAction] = []
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let detail: (Item) -> Detail

    @Environment(\.uiScale) private var zoom
    @State private var query = ""

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = q.isEmpty ? items : items.filter { searchText($0).localizedCaseInsensitiveContains(q) }
        HSplitView {
            VStack(spacing: 0) {
                listHeader
                List(selection: $selection) {
                    ForEach(shown) { item in row(item).tag(item.id) }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .zFont(.body)
                .overlay {
                    if items.isEmpty {
                        ContentUnavailableView {
                            Label(emptyTitle, systemImage: emptyIcon)
                        } description: {
                            Text("Press ⌘N to add one.")
                        }
                    } else if shown.isEmpty {
                        ContentUnavailableView.search(text: q)
                    }
                }
            }
            .frame(minWidth: 250 * zoom, idealWidth: 290 * zoom, maxWidth: 400 * zoom)

            Group {
                if let id = selection, let item = items.first(where: { $0.id == id }) {
                    detail(item)
                } else {
                    ContentUnavailableView(items.isEmpty ? emptyTitle : "No Selection", systemImage: emptyIcon)
                }
            }
            .frame(minWidth: 460 * zoom, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var listHeader: some View {
        VStack(spacing: 8 * zoom) {
            HStack(spacing: 8 * zoom) {
                HStack(spacing: 6 * zoom) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .zFont(.callout)
                        .foregroundStyle(.secondary)
                    TextField("Filter", text: $query)
                        .textFieldStyle(.plain)
                        .zFont(.body)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Clear filter")
                    }
                }
                .padding(.horizontal, 9 * zoom)
                .padding(.vertical, 6 * zoom)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))

                addControl
            }
            accessory
        }
        .padding(.horizontal, 12 * zoom)
        .padding(.top, 10 * zoom)
        .padding(.bottom, 6 * zoom)
    }

    @ViewBuilder private var addControl: some View {
        if addOptions.isEmpty {
            Button(action: onAdd) {
                Image(systemName: "plus").zFont(.body, weight: .semibold)
            }
            .buttonStyle(.zSquare)
            .keyboardShortcut("n", modifiers: .command)
            .help("\(addTitle) (⌘N)")
        } else {
            HStack(spacing: 0) {
                Button(action: onAdd) {
                    Image(systemName: "plus").zFont(.body, weight: .semibold)
                }
                .buttonStyle(.zSquare)
                .keyboardShortcut("n", modifiers: .command)
                .help("\(addTitle) (⌘N)")
                Menu {
                    ForEach(addOptions) { option in
                        Button(action: option.action) { Label(option.title, systemImage: option.icon) }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .nativeMenuItems()
                .zFrame(width: 20, height: 28)
                .help("More ways to add")
            }
        }
    }
}

extension CollectionBrowser where Accessory == EmptyView {
    init(items: [Item], selection: Binding<UUID?>, emptyTitle: String, emptyIcon: String,
         searchText: @escaping (Item) -> String, addTitle: String, onAdd: @escaping () -> Void,
         addOptions: [MenuAction] = [],
         @ViewBuilder row: @escaping (Item) -> Row, @ViewBuilder detail: @escaping (Item) -> Detail) {
        self.init(items: items, selection: selection, emptyTitle: emptyTitle, emptyIcon: emptyIcon,
                  searchText: searchText, addTitle: addTitle, onAdd: onAdd, addOptions: addOptions,
                  accessory: { EmptyView() }, row: row, detail: detail)
    }
}
