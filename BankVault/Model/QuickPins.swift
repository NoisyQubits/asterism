import Foundation

/// What the menu bar panel shows before you type: pinned personal details and pinned accounts.
/// Kept inside the encrypted vault.
struct QuickPins: Codable, Hashable {
    /// Detail keys (`QuickDetail.key`) in display order; nil until the owner changes them.
    var details: [String]?
    /// Account keys (`VaultTarget.key`) in display order.
    var accounts: [String] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        details = try c.decodeIfPresent([String].self, forKey: .details)
        accounts = try c.decode(.accounts, default: [])
    }
}

extension VaultTarget {
    var key: String {
        switch self {
        case .bank(let id): return "bank:\(id)"
        case .card(let id): return "card:\(id)"
        case .other(let id): return "other:\(id)"
        case .document(let id): return "doc:\(id)"
        case .profile: return "profile"
        }
    }

    init?(key: String) {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        if parts == ["profile"] { self = .profile; return }
        guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { return nil }
        switch parts[0] {
        case "bank": self = .bank(id)
        case "card": self = .card(id)
        case "other": self = .other(id)
        case "doc": self = .document(id)
        default: return nil
        }
    }
}

/// A personal detail that can be pinned and copied from the panel.
struct QuickDetail: Identifiable, Hashable {
    var key: String
    var title: String
    var icon: String
    var value: String
    var secret = false
    var id: String { key }

    /// Shown under the title: the value, or its last 4 characters for ID numbers and secrets.
    var preview: String {
        let flat = value.replacingOccurrences(of: "\n", with: ", ")
        return secret ? "•••• " + String(value.filter { !$0.isWhitespace }.suffix(4)) : flat
    }
}

extension VaultContents {
    /// Every copyable personal detail: profile fields, each email and phone, and document numbers.
    var quickDetails: [QuickDetail] {
        let p = profile
        var out: [QuickDetail] = []
        func add(_ key: String, _ title: String, _ icon: String, _ value: String, secret: Bool = false) {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { out.append(QuickDetail(key: key, title: title, icon: icon, value: v, secret: secret)) }
        }
        add("profile.name", "Name", "person", p.name)
        for e in p.emails {
            add("email.\(e.id)", p.emails.count > 1 && !e.label.isEmpty ? "Email · \(e.label)" : "Email", "envelope", e.value)
        }
        for ph in p.phones {
            add("phone.\(ph.id)", p.phones.count > 1 && !ph.label.isEmpty ? "Phone · \(ph.label)" : "Phone", "phone", ph.value)
        }
        add("profile.dob", "Date of Birth", "gift", p.dob)
        add("profile.address", "Address", "house", p.address)
        for kind in Profile.idKinds {
            if let doc = profileDocument(kind) { add("doc.\(kind.rawValue)", "\(kind.shortTitle) No.", kind.icon, doc.number, secret: true) }
        }
        add("profile.blood", "Blood Group", "drop", p.bloodGroup)
        add("profile.father", "Father's Name", "person.2", p.fatherName)
        add("profile.mother", "Mother's Name", "person.2", p.motherName)
        for f in p.customFields where !f.label.isEmpty {
            add("custom.\(f.id)", f.label, f.type.icon, f.value.value, secret: f.type == .secret)
        }
        return out
    }

    /// Pinned details in order; until the owner picks, a sensible default set.
    var pinnedDetails: [QuickDetail] {
        let all = quickDetails
        let keys = quickPins.details ?? {
            var d = ["profile.name"]
            if let e = profile.emails.first { d.append("email.\(e.id)") }
            if let ph = profile.phones.first { d.append("phone.\(ph.id)") }
            return d + ["profile.address", "doc.aadhaar", "doc.pan"]
        }()
        return keys.compactMap { k in all.first { $0.key == k } }
    }

    var pinnedAccounts: [VaultTarget] {
        quickPins.accounts.compactMap(VaultTarget.init(key:)).filter { exists($0) }
    }

    func exists(_ t: VaultTarget) -> Bool {
        switch t {
        case .bank(let id): return banks.contains { $0.id == id }
        case .card(let id): return cards.contains { $0.id == id }
        case .other(let id): return otherItems.contains { $0.id == id }
        case .document(let id): return documents.contains { $0.id == id }
        case .profile: return true
        }
    }

    /// Items with a working 2FA code, by name.
    var twoFactorItems: [(item: OtherItem, totp: TOTP)] {
        otherItems.compactMap { item in TOTP(item.totp.value).map { (item, $0) } }
            .sorted { $0.item.title.localizedCaseInsensitiveCompare($1.item.title) == .orderedAscending }
    }
}
