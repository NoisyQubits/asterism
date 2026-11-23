import SwiftUI

enum SidebarSection: String, Hashable, CaseIterable, Identifiable {
    case dashboard, profile, banks, cards, otherItems, documents, health, generator, recent, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .profile: return "My Profile"
        case .banks: return "Banks"
        case .cards: return "Cards"
        case .otherItems: return "Passwords & PINs"
        case .documents: return "Documents"
        case .health: return "Password Health"
        case .generator: return "Password Generator"
        case .recent: return "Recently Updated"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .profile: return "person.crop.circle.fill"
        case .banks: return "building.columns.fill"
        case .cards: return "creditcard.fill"
        case .otherItems: return "key.fill"
        case .documents: return "person.text.rectangle.fill"
        case .health: return "checkmark.shield.fill"
        case .generator: return "wand.and.stars"
        case .recent: return "clock.fill"
        case .settings: return "gearshape.fill"
        }
    }

    var color: Color {
        switch self {
        case .dashboard: return .indigo
        case .profile: return .purple
        case .banks: return .green
        case .cards: return .orange
        case .otherItems: return .blue
        case .documents: return .cyan
        case .health: return .red
        case .generator: return .teal
        case .recent: return .pink
        case .settings: return .gray
        }
    }
}

@MainActor
final class NavigationModel: ObservableObject {
    @Published var section: SidebarSection? = .dashboard
    @Published var selectedBank: UUID?
    @Published var selectedCard: UUID?
    @Published var cardFilter: CardKind?
    @Published var selectedOther: UUID?
    @Published var selectedDocument: UUID?
    @Published var searchText = ""

    func open(_ target: VaultTarget, in contents: VaultContents) {
        searchText = ""
        switch target {
        case .bank(let id):
            section = .banks
            selectedBank = id
        case .card(let id):
            if let kind = contents.cards.first(where: { $0.id == id })?.kind, cardFilter != nil, cardFilter != kind {
                cardFilter = nil
            }
            section = .cards
            selectedCard = id
        case .other(let id):
            section = .otherItems
            selectedOther = id
        case .document(let id):
            section = .documents
            selectedDocument = id
        case .profile:
            section = .profile
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var store: VaultStore
    @StateObject private var nav = NavigationModel()
    @Environment(\.uiScale) private var zoom

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.section) {
                Section {
                    ForEach([SidebarSection.dashboard, .profile, .banks, .cards, .otherItems, .documents]) { sidebarRow($0) }
                }
                Section {
                    sidebarRow(.health)
                    sidebarRow(.generator)
                    sidebarRow(.recent)
                    sidebarRow(.settings)
                }
            }
            .zFont(.body)
            .navigationSplitViewColumnWidth(min: 200 * zoom, ideal: 230 * zoom, max: 360 * zoom)
            .safeAreaInset(edge: .bottom) {
                Button {
                    store.lock()
                } label: {
                    Label("Lock Vault", systemImage: "lock.fill")
                        .zFont(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Lock now (⌃⌘L)")
                .padding(.horizontal, 16 * zoom)
                .padding(.vertical, 12 * zoom)
            }
        } detail: {
            Group {
                if !nav.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    SearchResultsView()
                } else {
                    switch nav.section ?? .dashboard {
                    case .dashboard: DashboardView()
                    case .profile: ProfileView().environment(\.usageTarget, .profile)
                    case .banks: BanksBrowser()
                    case .cards: CardsBrowser()
                    case .otherItems: OtherItemsBrowser()
                    case .documents: DocumentsBrowser()
                    case .health: PasswordHealthView()
                    case .generator: PasswordGeneratorView()
                    case .recent: RecentlyUpdatedView()
                    case .settings: SettingsView()
                    }
                }
            }
            .navigationTitle(nav.section?.title ?? "Asterism")
            .overlay(alignment: .bottom) { ToastOverlay() }
        }
        .searchable(text: $nav.searchText, placement: .sidebar, prompt: "Search")
        .environmentObject(nav)
        .onAppear(perform: applyDemoNavigation)
        .onReceive(QuickAccessController.shared.$openRequest) { target in
            guard let target else { return }
            nav.open(target, in: store.contents)
            QuickAccessController.shared.openRequest = nil
        }
    }

    private func sidebarRow(_ section: SidebarSection) -> some View {
        let count = count(for: section)
        return HStack(spacing: 9 * zoom) {
            IconTile(symbol: section.icon, color: section.color, size: 20)
            Text(section.title).zFont(.body).lineLimit(1)
            Spacer(minLength: 4)
            if count > 0 {
                Text("\(count)")
                    .zFont(.callout, monospacedDigit: true)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2 * zoom)
        .tag(section)
    }

    private func count(for section: SidebarSection) -> Int {
        switch section {
        case .banks: return store.contents.banks.count
        case .cards: return store.contents.cards.count
        case .otherItems: return store.contents.otherItems.count
        case .documents: return store.contents.documents.count
        case .health: return PasswordHealthReport.make(store.contents).needingAttention.count
        default: return 0
        }
    }

    private func applyDemoNavigation() {
        #if DEBUG
        guard store.isDemo, let raw = UserDefaults.standard.string(forKey: "demoSection"),
              let section = SidebarSection(rawValue: raw) else { return }
        nav.section = section
        let c = store.contents
        nav.selectedBank = c.banks.first?.id
        nav.selectedCard = c.cards.first?.id
        nav.selectedOther = c.otherItems.first?.id
        nav.selectedDocument = c.documents.first?.id
        #endif
    }
}

// MARK: - Shared row for vault targets

struct TargetRow: View {
    let target: VaultTarget
    let title: String
    let subtitle: String
    var trailing = ""
    @EnvironmentObject private var store: VaultStore

    var body: some View {
        ItemRow(title: title, subtitle: subtitle, trailing: trailing, chevron: true) {
            switch target {
            case .bank: EntryIcon(target: target, size: 30) { InitialsBadge(name: title, size: 30) }
            case .card(let id): CardTile(network: store.contents.cards.first { $0.id == id }?.network ?? "", size: 30)
            case .other(let id):
                let kind = store.contents.otherItems.first { $0.id == id }?.kind ?? .other
                EntryIcon(target: target, size: 30) { IconTile(symbol: kind.icon, color: kind.color, size: 30) }
            case .document(let id):
                let kind = store.contents.documents.first { $0.id == id }?.kind ?? .other
                IconTile(symbol: kind.icon, color: kind.color, size: 30)
            case .profile:
                ProfileAvatar(profile: store.contents.profile, size: 30)
            }
        }
    }
}

/// Full-width clickable row with a soft hover highlight.
struct NavRowButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false
    @Environment(\.uiScale) private var zoom

    var body: some View {
        Button(action: action) {
            label
                .contentShape(Rectangle())
                .background {
                    RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.06 : 0))
                        .padding(.horizontal, -8 * zoom)
                        .padding(.vertical, -5 * zoom)
                }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: - Search

struct SearchResultsView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel

    var body: some View {
        let hits = VaultSearch.search(nav.searchText, in: store.contents)
        if hits.isEmpty {
            ContentUnavailableView.search(text: nav.searchText)
        } else {
            Form {
                Section {
                    ForEach(hits) { hit in
                        NavRowButton { nav.open(hit.target, in: store.contents) } label: {
                            TargetRow(target: hit.target, title: hit.title, subtitle: hit.subtitle)
                        }
                    }
                } header: {
                    SectionHeader(title: "\(hits.count) Result\(hits.count == 1 ? "" : "s")", icon: "magnifyingglass")
                }
            }
            .formStyle(.panel)
        }
    }
}

// MARK: - Recently updated

struct RecentItem: Identifiable {
    var id: VaultTarget { target }
    let target: VaultTarget
    let title: String
    let kind: String
    let updatedAt: Date

    static func all(in c: VaultContents) -> [RecentItem] {
        var items: [RecentItem] = []
        items += c.banks.map { RecentItem(target: .bank($0.id), title: $0.name, kind: "Bank", updatedAt: $0.updatedAt) }
        items += c.cards.map { RecentItem(target: .card($0.id), title: $0.displayName, kind: $0.kind.title, updatedAt: $0.updatedAt) }
        items += c.otherItems.map {
            RecentItem(target: .other($0.id), title: $0.title, kind: $0.category.isEmpty ? $0.kind.title : $0.category, updatedAt: $0.updatedAt)
        }
        items += c.documents.map { RecentItem(target: .document($0.id), title: $0.displayName,
                                                  kind: $0.nickname.isEmpty ? ($0.holderName.isEmpty ? "Document" : $0.holderName) : $0.kind.title,
                                                  updatedAt: $0.updatedAt) }
        return items.sorted { $0.updatedAt > $1.updatedAt }
    }
}

struct RecentlyUpdatedView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel

    var body: some View {
        let items = RecentItem.all(in: store.contents)
        if items.isEmpty {
            ContentUnavailableView("Nothing Yet", systemImage: "clock")
        } else {
            Form {
                Section {
                    ForEach(items) { item in
                        NavRowButton { nav.open(item.target, in: store.contents) } label: {
                            TargetRow(target: item.target, title: item.title, subtitle: item.kind,
                                      trailing: item.updatedAt.formatted(.relative(presentation: .named)))
                        }
                    }
                }
            }
            .formStyle(.panel)
        }
    }
}

// MARK: - Renewals

struct ExpiringItem: Identifiable {
    let id = UUID()
    let target: VaultTarget
    let title: String
    let what: String
    let date: Date

    static func all(in c: VaultContents, now: Date = Date()) -> [ExpiringItem] {
        var items: [ExpiringItem] = []
        for doc in c.documents {
            for v in doc.validities where (ExpiryStatus(v.date, now: now) ?? .valid) != .valid {
                items.append(ExpiringItem(target: .document(doc.id), title: doc.displayName, what: v.label, date: v.date))
            }
        }
        for item in c.otherItems where item.kind == .apiKey {
            guard let date = DocDate.parse(item.replaceBy), (ExpiryStatus(date, now: now) ?? .valid) != .valid else { continue }
            items.append(ExpiringItem(target: .other(item.id), title: item.title, what: "Replace API key", date: date))
        }
        for card in c.cards {
            guard let m = card.expiryMonth, let y = card.expiryYear,
                  let first = Calendar.current.date(from: DateComponents(year: y, month: m, day: 1)),
                  let end = Calendar.current.date(byAdding: DateComponents(month: 1, day: -1), to: first),
                  (ExpiryStatus(end, now: now) ?? .valid) != .valid else { continue }
            items.append(ExpiringItem(target: .card(card.id), title: card.displayName, what: "Card expiry", date: end))
        }
        return items.sorted { $0.date < $1.date }
    }
}

struct ExpiringRow: View {
    let item: ExpiringItem

    var body: some View {
        let status = ExpiryStatus(item.date) ?? .valid
        TargetRow(target: item.target, title: item.title,
                  subtitle: "\(item.what) · \(DocDate.format(item.date))",
                  trailing: status == .expired ? "Expired" : DocDate.relative(item.date).capitalizedFirst)
    }
}
