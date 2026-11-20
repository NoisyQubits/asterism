import Foundation

/// What goes into the printable emergency kit for family. Saved so the next kit starts the same.
struct EmergencyKitOptions: Codable, Equatable {
    /// To family: where the recovery key is, who to call, what to do first.
    var note = ""
    /// Trusted people: CA, financial advisor, lawyer, employer HR, insurance agent.
    var contacts = ""
    var includeIDNumbers = true
    var includeAccountNumbers = true
    var includeLogins = true
    /// Passwords, PINs and unused backup codes. Off by default.
    var includePasswords = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        note = try c.decode(.note, default: "")
        contacts = try c.decode(.contacts, default: "")
        includeIDNumbers = try c.decode(.includeIDNumbers, default: true)
        includeAccountNumbers = try c.decode(.includeAccountNumbers, default: true)
        includeLogins = try c.decode(.includeLogins, default: true)
        includePasswords = try c.decode(.includePasswords, default: false)
    }
}

/// The kit's content, independent of how it's drawn.
struct EmergencyKit {
    struct Row: Hashable { var label: String; var value: String }
    struct Block: Hashable { var heading: String; var rows: [Row] }
    struct Section: Hashable { var title: String; var intro = ""; var blocks: [Block] }

    var owner: String
    var sections: [Section]

    var counts: (banks: Int, cards: Int, documents: Int, logins: Int) {
        func n(_ title: String) -> Int { sections.first { $0.title == title }?.blocks.count ?? 0 }
        return (n("Banks"), sections.first { $0.title == "Cards" }?.blocks.first?.rows.count ?? 0,
                sections.first { $0.title == "Identity Documents" }?.blocks.first?.rows.count ?? 0, n("Online Accounts"))
    }

    static func make(_ c: VaultContents, options o: EmergencyKitOptions) -> EmergencyKit {
        func rows(_ pairs: [(String, String)]) -> [Row] {
            pairs.filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { Row(label: $0.0, value: $0.1) }
        }
        func masked(_ s: String, show: Bool) -> String {
            let t = s.trimmingCharacters(in: .whitespaces)
            guard !show, t.count > 4 else { return t }
            return "•••• " + t.suffix(4)
        }
        var sections: [Section] = []

        let note = o.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let contacts = o.contacts.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty || !contacts.isEmpty {
            var blocks: [Block] = []
            if !note.isEmpty { blocks.append(Block(heading: "", rows: [Row(label: "", value: note)])) }
            if !contacts.isEmpty { blocks.append(Block(heading: "People to Contact", rows: [Row(label: "", value: contacts)])) }
            sections.append(Section(title: "Read This First", blocks: blocks))
        }

        let p = c.profile
        let about = rows([("Name", p.name), ("Date of Birth", p.dob), ("Blood Group", p.bloodGroup),
                          ("Father", p.fatherName), ("Mother", p.motherName)]
                         + p.phones.map { ($0.label.isEmpty ? "Phone" : "Phone · \($0.label)", $0.value) }
                         + p.emails.map { ($0.label.isEmpty ? "Email" : "Email · \($0.label)", $0.value) }
                         + [("Address", p.address)])
        if !about.isEmpty { sections.append(Section(title: "About Me", blocks: [Block(heading: "", rows: about)])) }

        let docs = c.documents.map { d -> Row in
            var value = masked(d.number, show: o.includeIDNumbers)
            if !d[DocKeys.expiry].isEmpty { value += (value.isEmpty ? "" : " · ") + "valid until \(d[DocKeys.expiry])" }
            let holder = d.holderName.isEmpty || d.holderName == p.name ? "" : " (\(d.holderName))"
            return Row(label: d.displayName + holder, value: value.isEmpty ? "Saved in Asterism" : value)
        }
        if !docs.isEmpty {
            sections.append(Section(title: "Identity Documents", intro: "Scans of these are in Asterism.",
                                    blocks: [Block(heading: "", rows: docs)]))
        }

        let banks = c.banks.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.map { b -> Block in
            var r: [Row] = []
            for a in b.accounts {
                let label = [a.accountType, a.holder].filter { !$0.isEmpty }.joined(separator: " · ")
                r += rows([(label.isEmpty ? "Account" : label, masked(a.accountNumber, show: o.includeAccountNumbers)),
                           ("   Customer ID", o.includeAccountNumbers ? a.customerId : ""),
                           ("   IFSC · Branch", [a.ifsc, a.branch].filter { !$0.isEmpty }.joined(separator: " · ")),
                           ("   Registered Mobile", a.registeredMobile)])
            }
            if o.includeLogins {
                for w in b.webAccess {
                    r += rows([(w.label.isEmpty ? "Net Banking" : w.label, w.loginURL), ("   User ID", w.userId),
                               ("   Password", o.includePasswords ? w.password.value : ""),
                               ("   Transaction Password", o.includePasswords ? w.transactionPassword.value : "")])
                }
                for m in b.mobileApps {
                    r += rows([("App", m.appName), ("   Login ID", m.loginId), ("   Login PIN", o.includePasswords ? m.loginPin.value : "")])
                }
            }
            return Block(heading: b.name.isEmpty ? "Bank" : b.name, rows: r.isEmpty ? [Row(label: "", value: "Details in Asterism")] : r)
        }
        if !banks.isEmpty {
            sections.append(Section(title: "Banks", intro: "Nominee and claim details are with each bank; contact the branch with a death certificate and ID.",
                                    blocks: banks))
        }

        let cards = c.cards.map { card in
            Row(label: card.displayName, value: [card.lastFour.isEmpty ? "" : "ending \(card.lastFour)", card.network,
                                                 card.expiryText.isEmpty ? "" : "expires \(card.expiryText)"]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
        }
        if !cards.isEmpty {
            sections.append(Section(title: "Cards", intro: "Call each issuer to block or close these. Full numbers and PINs are never printed.",
                                    blocks: [Block(heading: "", rows: cards)]))
        }

        if o.includeLogins {
            let items = c.otherItems.filter { ($0.kind == .website || $0.kind == .app) && (!$0.username.isEmpty || !$0.password.value.isEmpty) }
                .sorted {
                    let a = PasswordEntry.importance(title: $0.title, url: $0.url, category: $0.category, isBank: false)
                    let b = PasswordEntry.importance(title: $1.title, url: $1.url, category: $1.category, isBank: false)
                    return (a, $0.title.lowercased()) < (b, $1.title.lowercased())
                }
            let blocks = items.map { i -> Block in
                let codes = i.unusedBackupCodes.map(\.code)
                return Block(heading: i.title.isEmpty ? "Account" : i.title, rows: rows([
                    ("Website", i.url), ("User Name", i.username),
                    ("Password", o.includePasswords ? i.password.value : ""),
                    ("2-Step Verification", TOTP(i.totp.value) != nil ? "Codes come from Asterism" : ""),
                    ("Backup Codes", o.includePasswords ? codes.joined(separator: "  ") : (codes.isEmpty ? "" : "\(codes.count) saved in Asterism")),
                    ("Recovery", o.includePasswords ? i.recoveryInfo.value : ""),
                ]))
            }
            if !blocks.isEmpty {
                sections.append(Section(title: "Online Accounts",
                                        intro: "Email accounts first: they can reset the others. Most services have a process for a family member's account.",
                                        blocks: blocks))
            }
        }

        return EmergencyKit(owner: p.name, sections: sections)
    }
}
