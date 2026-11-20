import SwiftUI

struct CardsBrowser: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @State private var editing: Card?

    var body: some View {
        let filter = nav.cardFilter
        let cards = store.contents.cards
            .filter { filter == nil || $0.kind == filter }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        CollectionBrowser(items: cards, selection: $nav.selectedCard,
                          emptyTitle: filter.map { "No \($0.pluralTitle)" } ?? "No Cards",
                          emptyIcon: "creditcard",
                          searchText: { "\($0.displayName) \($0.issuer) \($0.network) \($0.holder) \($0.lastFour)" },
                          addTitle: "New \((filter ?? .debit).title)",
                          onAdd: { editing = Card(kind: filter ?? .debit) },
                          addOptions: CardKind.allCases.map { kind in
                              MenuAction(title: "New \(kind.title)", icon: kind == .debit ? "creditcard" : "creditcard.and.123") {
                                  editing = Card(kind: kind)
                              }
                          }) {
            ZSegmented(selection: $nav.cardFilter, options: [(CardKind?.none, "All", nil)]
                       + CardKind.allCases.map { (Optional($0), $0.shortTitle, nil) })
        } row: { card in
            ItemRow(title: card.displayName,
                    subtitle: [card.kind.shortTitle, card.network, store.contents.bank(card.bankId)?.name ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "),
                    trailing: card.lastFour.isEmpty ? "" : "•••• \(card.lastFour)") {
                CardTile(network: card.network, size: 30)
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(card.kind.color).zFrame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                            .offset(x: 3, y: 3)
                    }
            }
        } detail: { card in
            CardDetailView(card: card, onEdit: { editing = card }).environment(\.usageTarget, .card(card.id))
        }
        .sheet(item: $editing) { card in
            CardEditorView(original: card, isNew: !store.contents.cards.contains { $0.id == card.id }) { saved in
                store.upsertCard(saved)
                nav.open(.card(saved.id), in: store.contents)
            }
        }
    }
}

struct CardFace: View {
    let card: Card
    let bankName: String?

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(bankName ?? (card.issuer.isEmpty ? card.kind.title : card.issuer)).zFont(.headline)
                Spacer()
                Text(card.network.isEmpty ? "" : card.network).zFont(.subheadline, weight: .bold, italic: true)
            }
            Spacer()
            Image(systemName: "simcard.fill").zFont(.title2).foregroundStyle(.white.opacity(0.7)).rotationEffect(.degrees(90))
            Spacer()
            Text("••••  ••••  ••••  \(card.lastFour.isEmpty ? "••••" : card.lastFour)")
                .zFont(size: 17, weight: .medium, design: .monospaced)
            HStack(alignment: .bottom) {
                Text(card.holder.isEmpty ? " " : card.holder.uppercased()).zFont(.caption, weight: .medium)
                Spacer()
                Text(card.expiryText).zFont(.caption, design: .monospaced)
            }
            .padding(.top, 4)
        }
        .foregroundStyle(.white)
        .padding(18)
        .zFrame(width: 300, height: 189)
        .background(Self.gradient(for: card.network), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card.displayName), ending \(card.lastFour)")
    }

    static func gradient(for network: String) -> LinearGradient {
        let colors: [Color]
        switch network {
        case "Visa": colors = [Color(red: 0.12, green: 0.22, blue: 0.58), Color(red: 0.25, green: 0.45, blue: 0.90)]
        case "Mastercard": colors = [Color(red: 0.20, green: 0.20, blue: 0.24), Color(red: 0.45, green: 0.45, blue: 0.50)]
        case "RuPay": colors = [Color(red: 0.05, green: 0.38, blue: 0.32), Color(red: 0.18, green: 0.65, blue: 0.50)]
        case "American Express": colors = [Color(red: 0.10, green: 0.42, blue: 0.58), Color(red: 0.38, green: 0.68, blue: 0.82)]
        case "Diners Club", "Discover": colors = [Color(red: 0.55, green: 0.30, blue: 0.08), Color(red: 0.92, green: 0.55, blue: 0.18)]
        default: colors = [Color(red: 0.35, green: 0.25, blue: 0.60), Color(red: 0.60, green: 0.45, blue: 0.85)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct CardDetailView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    let card: Card
    let onEdit: () -> Void
    @State private var confirmDelete = false

    var body: some View {
        let bank = store.contents.bank(card.bankId)
        VStack(spacing: 0) {
        DetailActionBar(quick: QuickCopy.list(
            QuickCopy("Number", icon: "creditcard", risk: .standard, value: card.number.value.filter(\.isNumber)),
            QuickCopy("Expiry", icon: "calendar", value: card.expiryText),
            QuickCopy("CVV", icon: "lock.rectangle", risk: .high, value: card.cvc.value),
            QuickCopy("Name", icon: "person", value: card.holder)
        ), onEdit: onEdit, menu: [
            MenuAction(title: "Delete Card…", icon: "trash", destructive: true) { confirmDelete = true },
        ])
        Form {
            Section {
                DetailHero(title: card.displayName, subtitle: card.kind.title, updatedAt: card.updatedAt) {
                    CardFace(card: card, bankName: bank?.name).padding(.bottom, 6)
                }
            }

            Section {
                FieldRow(label: "Cardholder", value: card.holder, icon: "person")
                FieldRow(label: "Network", value: card.network, icon: "wave.3.right", copyable: false)
                FieldRow(label: "Issuer", value: card.issuer, icon: "building.columns", copyable: false)
                FieldRow(label: "Expiry", value: card.expiryText, icon: "calendar", monospaced: true)
                if let bank {
                    LabeledContent {
                        Button(bank.name) { nav.open(.bank(bank.id), in: store.contents) }.buttonStyle(.link)
                    } label: {
                        RowLabel(title: "Linked Bank", icon: "link")
                    }
                }
                if card.kind == .credit {
                    FieldRow(label: "Billing Cycle", value: card.billingCycle, icon: "calendar.badge.clock", copyable: false)
                }
            } header: {
                SectionHeader(title: "Details", icon: "info.circle")
            }

            Section {
                SecretRow(label: "Card Number", secret: card.number, icon: "creditcard", style: .cardNumber)
                SecretRow(label: "CVV", secret: card.cvc, icon: "lock.rectangle", risk: .high)
                SecretRow(label: "PIN", secret: card.pin, icon: "circle.grid.3x3", risk: .high)
                if card.number.value.isEmpty && card.cvc.value.isEmpty && card.pin.value.isEmpty {
                    Text("No secrets stored.").foregroundStyle(.secondary)
                }
            } header: {
                SectionHeader(title: "Secrets", icon: "lock")
            }

            if !card.notes.isEmpty {
                Section {
                    Text(card.notes).textSelection(.enabled).foregroundStyle(.secondary)
                } header: {
                    SectionHeader(title: "Notes", icon: "note.text")
                }
            }
        }
        .formStyle(.panel)
        }
        .confirmationDialog("Delete \(card.displayName)?", isPresented: $confirmDelete) {
            Button("Delete Card", role: .destructive) { store.deleteCard(card.id) }
        } message: {
            Text("Older encrypted backups still contain this card.")
        }
    }
}

struct CardEditorView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let original: Card
    let isNew: Bool
    let onSave: (Card) -> Void
    @State private var draft: Card

    init(original: Card, isNew: Bool, onSave: @escaping (Card) -> Void) {
        self.original = original
        self.isNew = isNew
        self.onSave = onSave
        _draft = State(initialValue: original)
    }

    private let years: [Int] = {
        let y = Calendar.current.component(.year, from: Date())
        return Array((y - 10)...(y + 15))
    }()

    var body: some View {
        EditorSheet(title: isNew ? "New \(draft.kind.title)" : "Edit \(original.displayName)",
                    canSave: true, onCancel: { dismiss() }, onSave: save) {
            CardTile(network: draft.network)
        } content: {
            Section {
                ZSegmented(selection: $draft.kind,
                           options: CardKind.allCases.map { ($0, $0.title, $0 == .debit ? "creditcard" : "creditcard.and.123") })
                IconField(title: "Nickname", icon: "textformat", text: $draft.nickname, prompt: "e.g. Millennia")
                IconField(title: "Issuer", icon: "building.columns", text: $draft.issuer)
                PickerRow(title: "Network", icon: "wave.3.right", selection: $draft.network,
                          options: [("", "None")] + Card.networks.map { ($0, $0) })
                IconField(title: "Cardholder", icon: "person", text: $draft.holder)
                PickerRow(title: "Linked Bank", icon: "link", selection: $draft.bankId,
                          options: [(UUID?.none, "None")] + store.contents.banks.sorted { $0.name < $1.name }.map { (Optional($0.id), $0.name) })
            }
            Section {
                SecretInput(label: "Card Number", secret: $draft.number, icon: "creditcard", allowHistory: false)
                LabeledContent {
                    HStack {
                        ZMenuPicker(title: "Month", selection: $draft.expiryMonth,
                                    options: [(Int?.none, "MM")] + (1...12).map { (Optional($0), String(format: "%02d", $0)) })
                        ZMenuPicker(title: "Year", selection: $draft.expiryYear,
                                    options: [(Int?.none, "YYYY")] + years.map { (Optional($0), String($0)) })
                    }
                    .fixedSize()
                } label: {
                    RowLabel(title: "Expiry", icon: "calendar")
                }
                SecretInput(label: "CVV", secret: $draft.cvc, icon: "lock.rectangle", risk: .high, allowHistory: false)
                SecretInput(label: "PIN", secret: $draft.pin, icon: "circle.grid.3x3", risk: .high)
            } header: {
                SectionHeader(title: "Secrets", icon: "lock")
            }
            Section {
                if draft.kind == .credit {
                    IconField(title: "Billing Cycle", icon: "calendar.badge.clock", text: $draft.billingCycle, prompt: "Statement 5th, due 25th")
                }
                IconField(title: "Notes", icon: "note.text", text: $draft.notes, multiline: true)
            }
        }
        .zSheetFrame(minWidth: 560, idealWidth: 620, minHeight: 560, idealHeight: 660)
    }

    private func save() {
        var card = draft
        card.number.value = card.number.value.trimmingCharacters(in: .whitespaces)
        card.carryHistory(from: original)
        card.updatedAt = Date()
        onSave(card)
        dismiss()
    }
}
