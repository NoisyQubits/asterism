import Foundation

enum VaultTarget: Hashable {
    case bank(UUID)
    case card(UUID)
    case other(UUID)
    case document(UUID)
    case profile
}

struct SearchHit: Identifiable, Hashable {
    var id: VaultTarget { target }
    let target: VaultTarget
    let title: String
    let subtitle: String
    let systemImage: String
}

/// In-memory only, and only over non-secret fields (spec §7.4).
/// Never matches passwords, PINs, CVV, security answers or history.
enum VaultSearch {
    static func search(_ rawQuery: String, in contents: VaultContents) -> [SearchHit] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let isDigits = query.allSatisfy(\.isNumber)

        func has(_ field: String) -> Bool { field.localizedCaseInsensitiveContains(query) }
        func lastFourMatches(_ lastFour: String) -> Bool { isDigits && !lastFour.isEmpty && lastFour.contains(query) }

        var hits: [SearchHit] = []

        for bank in contents.banks {
            var reason: String?
            if has(bank.name) || has(bank.nickname) { reason = bank.nickname }
            else if let tag = bank.tags.first(where: has) { reason = "Tag: \(tag)" }
            else if let w = bank.webAccess.first(where: { has($0.userId) || has($0.label) }) { reason = "Web: \(w.userId)" }
            else if let m = bank.mobileApps.first(where: { has($0.loginId) || has($0.appName) }) { reason = "App: \(m.appName)" }
            else if let a = bank.accounts.first(where: { lastFourMatches($0.lastFour) || has($0.holder) }) {
                reason = "Account ••\(a.lastFour)"
            }
            if let reason {
                hits.append(SearchHit(target: .bank(bank.id), title: bank.name, subtitle: reason, systemImage: "building.columns"))
            }
        }

        for card in contents.cards {
            let bankName = contents.bank(card.bankId)?.name ?? ""
            if has(card.nickname) || has(card.issuer) || has(card.holder) || has(card.network) || has(bankName)
                || lastFourMatches(card.lastFour) {
                hits.append(SearchHit(target: .card(card.id), title: card.displayName,
                                      subtitle: "\(card.kind.title) ••\(card.lastFour)",
                                      systemImage: "creditcard"))
            }
        }

        for item in contents.otherItems {
            let codesMatch = !item.backupCodes.isEmpty && (has("backup codes") || has("recovery codes"))
            if has(item.title) || has(item.category) || has(item.username) || has(item.host) || item.tags.contains(where: has) || codesMatch {
                hits.append(SearchHit(target: .other(item.id), title: item.title,
                                      subtitle: item.subtitle.isEmpty ? item.kind.title : item.subtitle,
                                      systemImage: item.kind.icon))
            }
        }
        let p = contents.profile
        if !p.isEmpty, has(p.name) || has("my profile") || has("me") && query.count <= 2
            || p.emails.contains(where: { has($0.value) }) || p.phones.contains(where: { has($0.value) }) {
            hits.append(SearchHit(target: .profile, title: p.name.isEmpty ? "My Profile" : p.name,
                                  subtitle: "My Profile", systemImage: "person.crop.circle"))
        }

        for doc in contents.documents {
            if has(doc.displayName) || has(doc.kind.title) || has(doc.kind.shortTitle) || has(doc.holderName) || has(doc.nickname) {
                hits.append(SearchHit(target: .document(doc.id), title: doc.displayName,
                                      subtitle: doc.subtitle.isEmpty ? doc.kind.title : doc.subtitle,
                                      systemImage: doc.kind.icon))
            }
        }
        return hits
    }
}
