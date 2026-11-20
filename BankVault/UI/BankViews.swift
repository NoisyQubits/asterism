import SwiftUI

struct BanksBrowser: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @State private var editing: Bank?

    var body: some View {
        let banks = store.contents.banks.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        CollectionBrowser(items: banks, selection: $nav.selectedBank,
                          emptyTitle: "No Banks", emptyIcon: "building.columns",
                          searchText: { "\($0.name) \($0.nickname) \($0.tags.joined(separator: " "))" },
                          addTitle: "New Bank", onAdd: { editing = Bank() }) { bank in
            let sub = [bank.nickname,
                       bank.accounts.isEmpty ? "" : "\(bank.accounts.count) account\(bank.accounts.count == 1 ? "" : "s")"]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            ItemRow(title: bank.name, subtitle: sub) {
                EntryIcon(target: .bank(bank.id), size: 30) { InitialsBadge(name: bank.name, size: 30) }
            }
        } detail: { bank in
            BankDetailView(bank: bank, onEdit: { editing = bank }).environment(\.usageTarget, .bank(bank.id))
        }
        .sheet(item: $editing) { bank in
            BankEditorView(original: bank, isNew: !store.contents.banks.contains { $0.id == bank.id }) { saved in
                store.upsertBank(saved)
                nav.selectedBank = saved.id
            }
        }
    }
}

struct BankDetailView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    let bank: Bank
    let onEdit: () -> Void
    @State private var confirmDelete = false
    @State private var newCard: Card?

    private var quickCopy: [QuickCopy] {
        let account = bank.accounts.first
        let web = bank.webAccess.first
        return QuickCopy.list(
            account.map { QuickCopy("Account No.", icon: "number", value: $0.accountNumber) },
            account.map { QuickCopy("IFSC", icon: "building.2", value: $0.ifsc) },
            web.map { QuickCopy("User ID", icon: "person.crop.circle", value: $0.userId) },
            web.map { QuickCopy("Password", icon: "key", risk: .standard, value: $0.password.value) }
        )
    }

    private var website: URL? {
        guard let raw = bank.webAccess.first?.loginURL, let url = URL(string: raw),
              let scheme = url.scheme, scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    var body: some View {
        let cards = store.contents.cards.filter { $0.bankId == bank.id }
        VStack(spacing: 0) {
        DetailActionBar(quick: quickCopy, website: website, onEdit: onEdit, menu: [
            MenuAction(title: "Add Debit Card", icon: "creditcard") { newCard = Card(kind: .debit, bankId: bank.id, issuer: bank.name) },
            MenuAction(title: "Add Credit Card", icon: "creditcard.and.123") { newCard = Card(kind: .credit, bankId: bank.id, issuer: bank.name) },
            MenuAction(title: "Delete Bank…", icon: "trash", destructive: true) { confirmDelete = true },
        ])
        Form {
            Section {
                DetailHero(title: bank.name, subtitle: bank.nickname, tags: bank.tags, updatedAt: bank.updatedAt) {
                    EntryIcon(target: .bank(bank.id), size: 64) { InitialsBadge(name: bank.name, size: 64) }
                        .siteIconEditing(.bank(bank.id))
                }
                if bank.accounts.isEmpty && bank.webAccess.isEmpty && bank.mobileApps.isEmpty && cards.isEmpty {
                    Text("No details yet. Click Edit to add accounts and logins.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }

            ForEach(bank.accounts) { account in
                Section {
                    FieldRow(label: "Account Holder", value: account.holder, icon: "person")
                    FieldRow(label: "Account Number", value: account.accountNumber, icon: "number", monospaced: true)
                    FieldRow(label: "Customer ID", value: account.customerId, icon: "person.text.rectangle", monospaced: true)
                    FieldRow(label: "Previous Customer IDs", value: account.previousCustomerIds, icon: "clock.arrow.circlepath", monospaced: true)
                    FieldRow(label: "Branch", value: account.branch, icon: "mappin.and.ellipse")
                    FieldRow(label: "IFSC", value: account.ifsc, icon: "building.2", monospaced: true)
                    FieldRow(label: "MICR", value: account.micr, icon: "barcode", monospaced: true)
                    FieldRow(label: "Registered Mobile", value: account.registeredMobile, icon: "phone")
                    FieldRow(label: "Registered Email", value: account.registeredEmail, icon: "envelope")
                    FieldRow(label: "Notes", value: account.notes, icon: "note.text", copyable: false)
                } header: {
                    SectionHeader(title: "\(account.accountType) Account\(account.lastFour.isEmpty ? "" : " ••\(account.lastFour)")",
                                  icon: "banknote")
                }
            }

            ForEach(bank.webAccess) { web in
                Section {
                    FieldRow(label: "Website", value: web.loginURL, icon: "link", isURL: true)
                    FieldRow(label: "User ID", value: web.userId, icon: "person.crop.circle", monospaced: true)
                    SecretRow(label: "Password", secret: web.password, icon: "key")
                    SecretRow(label: "Transaction Password", secret: web.transactionPassword, icon: "key.horizontal", risk: .high)
                    FieldRow(label: "Notes", value: web.notes, icon: "note.text", copyable: false)
                } header: {
                    SectionHeader(title: web.label.isEmpty ? "Net Banking" : web.label, icon: "globe")
                }
            }

            ForEach(bank.mobileApps) { app in
                Section {
                    FieldRow(label: "Login ID", value: app.loginId, icon: "person.crop.circle", monospaced: true)
                    SecretRow(label: "Login PIN", secret: app.loginPin, icon: "circle.grid.3x3", risk: .high)
                    SecretRow(label: "Transaction PIN", secret: app.transactionPin, icon: "arrow.left.arrow.right.circle", risk: .high)
                    FieldRow(label: "Notes", value: app.notes, icon: "note.text", copyable: false)
                } header: {
                    SectionHeader(title: app.appName.isEmpty ? "Mobile App" : app.appName, icon: "iphone")
                }
            }

            if !cards.isEmpty {
                Section {
                    ForEach(cards) { card in
                        NavRowButton { nav.open(.card(card.id), in: store.contents) } label: {
                            ItemRow(title: card.displayName, subtitle: card.kind.title,
                                    trailing: card.lastFour.isEmpty ? "" : "•••• \(card.lastFour)", chevron: true) {
                                CardTile(network: card.network, size: 30)
                            }
                        }
                    }
                } header: {
                    SectionHeader(title: "Cards", icon: "creditcard")
                }
            }

            if !bank.securityQuestions.isEmpty {
                Section {
                    ForEach(bank.securityQuestions) { q in
                        SecretRow(label: q.question.isEmpty ? "Question" : q.question, secret: q.answer,
                                  icon: "questionmark.circle", risk: .high)
                    }
                } header: {
                    SectionHeader(title: "Security Questions", icon: "questionmark.bubble")
                }
            }

            if !bank.customFields.isEmpty {
                Section {
                    ForEach(bank.customFields) { CustomFieldRow(field: $0) }
                } header: {
                    SectionHeader(title: "Custom Fields", icon: "list.bullet.rectangle")
                }
            }

            if !bank.notes.isEmpty {
                Section {
                    Text(bank.notes).textSelection(.enabled).foregroundStyle(.secondary)
                } header: {
                    SectionHeader(title: "Notes", icon: "note.text")
                }
            }
        }
        .formStyle(.panel)
        }
        .confirmationDialog("Delete \(bank.name)?", isPresented: $confirmDelete) {
            Button("Delete Bank", role: .destructive) { store.deleteBank(bank.id) }
        } message: {
            Text("Accounts, logins and security questions for this bank will be deleted. Linked cards are kept but unlinked. Older encrypted backups still contain this data.")
        }
        .sheet(item: $newCard) { card in
            CardEditorView(original: card, isNew: true) { saved in store.upsertCard(saved) }
        }
    }
}

struct BankEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let original: Bank
    let isNew: Bool
    let onSave: (Bank) -> Void

    @State private var draft: Bank
    @State private var tagsText: String

    init(original: Bank, isNew: Bool, onSave: @escaping (Bank) -> Void) {
        self.original = original
        self.isNew = isNew
        self.onSave = onSave
        _draft = State(initialValue: original)
        _tagsText = State(initialValue: original.tags.joined(separator: ", "))
    }

    var body: some View {
        EditorSheet(title: isNew ? "New Bank" : "Edit \(original.name)",
                    canSave: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty,
                    onCancel: { dismiss() }, onSave: save) {
            InitialsBadge(name: draft.name.isEmpty ? "?" : draft.name, size: 28)
        } content: {
            Section {
                IconField(title: "Bank Name", icon: "building.columns", text: $draft.name)
                IconField(title: "Nickname", icon: "textformat", text: $draft.nickname)
                IconField(title: "Tags", icon: "tag", text: $tagsText, prompt: "salary, joint")
                IconField(title: "Notes", icon: "note.text", text: $draft.notes, multiline: true)
            }

            ForEach(draft.accounts) { account in
                AccountEditor(account: elementBinding($draft.accounts, account)) {
                    draft.accounts.removeAll { $0.id == account.id }
                }
            }
            ForEach(draft.webAccess) { web in
                WebAccessEditor(web: elementBinding($draft.webAccess, web)) {
                    draft.webAccess.removeAll { $0.id == web.id }
                }
            }
            ForEach(draft.mobileApps) { app in
                MobileAppEditor(app: elementBinding($draft.mobileApps, app)) {
                    draft.mobileApps.removeAll { $0.id == app.id }
                }
            }

            if !draft.securityQuestions.isEmpty {
                Section {
                    ForEach(draft.securityQuestions) { q in
                        let binding = elementBinding($draft.securityQuestions, q)
                        IconField(title: "Question", icon: "questionmark.circle", text: binding.question)
                        SecretInput(label: "Answer", secret: binding.answer, icon: "text.bubble", risk: .high)
                        RemoveRow(title: "Remove Question") { draft.securityQuestions.removeAll { $0.id == q.id } }
                    }
                } header: {
                    SectionHeader(title: "Security Questions", icon: "questionmark.bubble")
                }
            }

            if !draft.customFields.isEmpty {
                CustomFieldsEditor(fields: $draft.customFields)
            }

            Section {
                addButton("Account", icon: "banknote") { draft.accounts.append(BankAccount()) }
                addButton("Net Banking Login", icon: "globe") { draft.webAccess.append(WebAccess()) }
                addButton("Mobile App", icon: "iphone") {
                    draft.mobileApps.append(MobileAccess(appName: draft.name.isEmpty ? "" : "\(draft.name) app"))
                }
                addButton("Security Question", icon: "questionmark.bubble") { draft.securityQuestions.append(SecurityQuestion()) }
                addButton("Custom Field", icon: "list.bullet.rectangle") { draft.customFields.append(CustomField()) }
            } header: {
                SectionHeader(title: "Add", icon: "plus.circle")
            } footer: {
                Text("Add cards from the bank's \(Image(systemName: "ellipsis.circle")) menu or the Cards sections.")
                    .zFont(.caption).foregroundStyle(.secondary)
            }
        }
        .zSheetFrame(minWidth: 620, idealWidth: 680, minHeight: 620, idealHeight: 760)
    }

    private func addButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: "plus.circle.fill").foregroundStyle(.green)
            }
        }
        .buttonStyle(.borderless)
        .help("Add \(title)")
    }

    private func save() {
        var bank = draft
        bank.name = bank.name.trimmingCharacters(in: .whitespacesAndNewlines)
        bank.tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        bank.carryHistory(from: original)
        bank.updatedAt = Date()
        onSave(bank)
        dismiss()
    }
}

private struct AccountEditor: View {
    @Binding var account: BankAccount
    let onRemove: () -> Void

    var body: some View {
        Section {
            PickerRow(title: "Type", icon: "banknote", selection: $account.accountType,
                      options: ["Savings", "Current", "Salary", "Fixed Deposit", "Recurring Deposit", "NRE", "NRO", "PPF", "Loan", "Other"].map { ($0, $0) })
            IconField(title: "Account Holder", icon: "person", text: $account.holder)
            IconField(title: "Account Number", icon: "number", text: $account.accountNumber)
            IconField(title: "Customer ID", icon: "person.text.rectangle", text: $account.customerId)
            IconField(title: "Previous Customer IDs", icon: "clock.arrow.circlepath", text: $account.previousCustomerIds)
            IconField(title: "Branch", icon: "mappin.and.ellipse", text: $account.branch)
            IconField(title: "IFSC", icon: "building.2", text: $account.ifsc)
            IconField(title: "MICR", icon: "barcode", text: $account.micr)
            IconField(title: "Registered Mobile", icon: "phone", text: $account.registeredMobile)
            IconField(title: "Registered Email", icon: "envelope", text: $account.registeredEmail)
            IconField(title: "Notes", icon: "note.text", text: $account.notes, multiline: true)
            RemoveRow(title: "Remove Account", action: onRemove)
        } header: {
            SectionHeader(title: "Account", icon: "banknote")
        }
    }
}

private struct WebAccessEditor: View {
    @Binding var web: WebAccess
    let onRemove: () -> Void

    var body: some View {
        Section {
            IconField(title: "Label", icon: "textformat", text: $web.label)
            IconField(title: "Website", icon: "link", text: $web.loginURL, prompt: "https://")
            IconField(title: "User ID", icon: "person.crop.circle", text: $web.userId)
            SecretInput(label: "Password", secret: $web.password, icon: "key", generator: true)
            SecretInput(label: "Transaction Password", secret: $web.transactionPassword, icon: "key.horizontal", risk: .high, generator: true)
            IconField(title: "Notes", icon: "note.text", text: $web.notes, multiline: true)
            RemoveRow(title: "Remove Login", action: onRemove)
        } header: {
            SectionHeader(title: "Net Banking", icon: "globe")
        }
    }
}

private struct MobileAppEditor: View {
    @Binding var app: MobileAccess
    let onRemove: () -> Void

    var body: some View {
        Section {
            IconField(title: "App Name", icon: "app", text: $app.appName)
            IconField(title: "Login ID", icon: "person.crop.circle", text: $app.loginId)
            SecretInput(label: "Login PIN", secret: $app.loginPin, icon: "circle.grid.3x3", risk: .high)
            SecretInput(label: "Transaction PIN", secret: $app.transactionPin, icon: "arrow.left.arrow.right.circle", risk: .high)
            IconField(title: "Notes", icon: "note.text", text: $app.notes, multiline: true)
            RemoveRow(title: "Remove App", action: onRemove)
        } header: {
            SectionHeader(title: "Mobile App", icon: "iphone")
        }
    }
}
