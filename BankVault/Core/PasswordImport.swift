import Foundation

/// RFC 4180 CSV: quoted fields, escaped quotes, embedded commas and newlines, CRLF/LF.
enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = iterator.next()

        func endField() { row.append(field); field = "" }
        func endRow() {
            endField()
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }

        while let ch = pending {
            pending = iterator.next()
            if inQuotes {
                if ch == "\"" {
                    if pending == "\"" { field.unicodeScalars.append("\""); pending = iterator.next() }
                    else { inQuotes = false }
                } else {
                    field.unicodeScalars.append(ch)
                }
            } else {
                switch ch {
                case "\"": inQuotes = true
                case ",": endField()
                case "\r":
                    if pending == "\n" { pending = iterator.next() }
                    endRow()
                case "\n": endRow()
                case "\u{FEFF}": break   // BOM
                default: field.unicodeScalars.append(ch)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}

struct ImportCandidate: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var url: String
    var username: String
    var password: String
    var notes: String
    var totp: String
    var kind: ItemKind
    var isDuplicate = false
    var selected = true
    var source = ""
    /// Only Firefox exports say when a password last changed.
    var changedAt: Date?
}

struct ImportResult {
    var source: String
    var candidates: [ImportCandidate]
    var skippedRows: Int
}

enum ImportError: LocalizedError {
    case unreadable
    case unrecognisedColumns([String])
    case empty

    var errorDescription: String? {
        switch self {
        case .unreadable: return "The file couldn't be read as text. Choose the .csv file your password manager exported."
        case .unrecognisedColumns(let header):
            return "Couldn't find a password column. Columns found: \(header.prefix(10).joined(separator: ", "))"
        case .empty: return "The file contains no passwords."
        }
    }
}

/// Maps CSV exports from common password managers into vault items. Detection is by header names,
/// so it works for Google/Chrome, Apple Passwords/Safari, Firefox, Edge, Bitwarden, 1Password and similar.
enum PasswordImporter {
    private static let titleKeys = ["name", "title", "account", "login_name"]
    private static let urlKeys = ["url", "login_uri", "website", "web site", "origin", "hostname", "login_url"]
    private static let usernameKeys = ["username", "login_username", "user name", "login", "email", "user"]
    private static let passwordKeys = ["password", "login_password", "pass"]
    private static let notesKeys = ["note", "notes", "extra", "comments"]
    private static let totpKeys = ["otpauth", "login_totp", "totp", "otp", "one-time password"]

    static func load(_ url: URL, existing: [OtherItem]) throws -> ImportResult {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ImportError.unreadable
        }
        return try parse(text, existing: existing)
    }

    static func parse(_ text: String, existing: [OtherItem]) throws -> ImportResult {
        let rows = CSV.parse(text)
        guard let header = rows.first else { throw ImportError.empty }
        let normalized = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }

        func column(_ keys: [String]) -> Int? {
            for key in keys { if let i = normalized.firstIndex(of: key) { return i } }
            return nil
        }
        guard let passwordCol = column(passwordKeys) else { throw ImportError.unrecognisedColumns(header) }
        let titleCol = column(titleKeys)
        let urlCol = column(urlKeys)
        let userCol = column(usernameKeys)
        let notesCol = column(notesKeys)
        let totpCol = column(totpKeys)
        let typeCol = normalized.firstIndex(of: "type")   // Bitwarden: login / note / card / identity
        let changedCol = normalized.firstIndex(of: "timepasswordchanged")   // Firefox, milliseconds

        let source = detectSource(normalized)
        let existingKeys = Set(existing.map { dedupeKey(url: $0.url, username: $0.username, password: $0.password.value) })
        var seen = Set<String>()
        var candidates: [ImportCandidate] = []
        var skipped = 0

        for row in rows.dropFirst() {
            func value(_ col: Int?) -> String {
                guard let col, col < row.count else { return "" }
                return row[col].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let typeCol, typeCol < row.count, !row[typeCol].isEmpty, row[typeCol].lowercased() != "login" {
                skipped += 1
                continue
            }
            let password = value(passwordCol)
            let username = value(userCol)
            let rawURL = value(urlCol)
            if password.isEmpty && username.isEmpty { skipped += 1; continue }

            let (url, kind, appName) = classify(rawURL)
            var title = value(titleCol)
            if title.isEmpty || title == rawURL { title = appName ?? host(url) ?? rawURL }
            if title.isEmpty { title = username.isEmpty ? "Imported login" : username }

            let key = dedupeKey(url: url, username: username, password: password)
            var candidate = ImportCandidate(title: title, url: url, username: username, password: password,
                                            notes: value(notesCol), totp: value(totpCol), kind: kind)
            candidate.source = source
            if let ms = Double(value(changedCol)), ms > 0 { candidate.changedAt = Date(timeIntervalSince1970: ms / 1000) }
            if existingKeys.contains(key) || seen.contains(key) {
                candidate.isDuplicate = true
                candidate.selected = false
            }
            seen.insert(key)
            candidates.append(candidate)
        }
        guard !candidates.isEmpty else { throw ImportError.empty }
        return ImportResult(source: source, candidates: candidates, skippedRows: skipped)
    }

    static func makeItem(_ c: ImportCandidate, category: String) -> OtherItem {
        var item = OtherItem(kind: c.kind, category: category, title: c.title, url: c.url, username: c.username)
        item.password = SecretValue(c.password)
        item.password.changedAt = c.changedAt
        item.totp = SecretValue(c.totp)
        item.notes = c.notes
        return item
    }

    /// Android app logins from Google come as `android://<hash>@com.example.app/`.
    private static func classify(_ raw: String) -> (url: String, kind: ItemKind, appName: String?) {
        let lower = raw.lowercased()
        if lower.hasPrefix("android://") {
            let package = raw.split(separator: "@").last.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "/")) } ?? ""
            let name = package.split(separator: ".").last.map { $0.prefix(1).uppercased() + $0.dropFirst() }
            return ("", .app, name ?? package)
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return (raw, .website, nil) }
        if !raw.isEmpty && raw.contains(".") && !raw.contains(" ") { return ("https://" + raw, .website, nil) }
        return (raw, .other, nil)
    }

    static func host(_ url: String) -> String? {
        guard let h = URL(string: url)?.host(), !h.isEmpty else { return nil }
        return h.replacingOccurrences(of: "www.", with: "")
    }

    private static func dedupeKey(url: String, username: String, password: String) -> String {
        "\(host(url) ?? url.lowercased())|\(username.lowercased())|\(password)"
    }

    private static func detectSource(_ header: [String]) -> String {
        let set = Set(header)
        if set.contains("login_uri") { return "Bitwarden" }
        if set.contains("httprealm") || set.contains("formactionorigin") { return "Firefox" }
        if set.contains("otpauth") && set.contains("title") { return header.contains("archived") ? "1Password" : "Apple Passwords" }
        if set == ["name", "url", "username", "password", "note"] || set == ["name", "url", "username", "password"] {
            return "Google Password Manager / Chrome"
        }
        return "CSV"
    }
}

// MARK: - Merging several exports

/// One login after merging every chosen export and comparing with the vault.
struct MergedLogin: Identifiable, Hashable {
    struct Option: Hashable {
        var password: String
        var sources: [String]
        var changedAt: Date?
    }

    enum Status: Hashable {
        case new
        /// Already in the vault with a different password.
        case update
        /// Already in the vault with this password.
        case same
    }

    let id = UUID()
    var title: String
    var url: String
    var username: String
    var kind: ItemKind
    var notes = ""
    var totp = ""
    var options: [Option]
    var choice = 0
    var existingID: UUID?
    var existingTitle = ""
    var existingPassword: String?
    var selected = true

    var password: String { options[choice].password }
    var isConflict: Bool { options.count > 1 }
    var sources: [String] { Array(Set(options.flatMap(\.sources))).sorted() }

    var status: Status {
        guard existingID != nil else { return .new }
        return existingPassword == password ? .same : .update
    }
}

extension PasswordImporter {
    /// Combines logins from several exports (Apple, Google, Chrome, Firefox…): the same site and
    /// user name become one login; different passwords for it become choices.
    static func merge(_ results: [ImportResult], existing: [OtherItem]) -> [MergedLogin] {
        func key(kind: ItemKind, url: String, title: String, username: String) -> String {
            let place = kind == .website ? (host(url) ?? url.lowercased()) : title.lowercased()
            return "\(place)|\(username.lowercased())"
        }
        var order: [String] = []
        var groups: [String: [ImportCandidate]] = [:]
        for c in results.flatMap(\.candidates) {
            let k = key(kind: c.kind, url: c.url, title: c.title, username: c.username)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(c)
        }
        let existingByKey = Dictionary(existing.map { (key(kind: $0.kind == .app ? .app : ($0.url.isEmpty ? .other : .website),
                                                            url: $0.url, title: $0.title, username: $0.username), $0) },
                                       uniquingKeysWith: { a, _ in a })

        return order.map { k in
            let list = groups[k]!
            var options: [MergedLogin.Option] = []
            for c in list {
                if let i = options.firstIndex(where: { $0.password == c.password }) {
                    if !options[i].sources.contains(c.source) { options[i].sources.append(c.source) }
                    if let d = c.changedAt, d > (options[i].changedAt ?? .distantPast) { options[i].changedAt = d }
                } else {
                    options.append(MergedLogin.Option(password: c.password, sources: [c.source], changedAt: c.changedAt))
                }
            }
            let first = list[0]
            var m = MergedLogin(title: first.title, url: first.url, username: first.username, kind: first.kind, options: options)
            m.notes = list.first { !$0.notes.isEmpty }?.notes ?? ""
            m.totp = list.first { !$0.totp.isEmpty }?.totp ?? ""
            // Prefer the newest dated password, else the one most sources agree on.
            if let dated = options.indices.filter({ options[$0].changedAt != nil })
                .max(by: { options[$0].changedAt! < options[$1].changedAt! }) {
                m.choice = dated
            } else if let most = options.indices.max(by: { options[$0].sources.count < options[$1].sources.count }) {
                m.choice = most
            }
            if let item = existingByKey[k] {
                m.existingID = item.id
                m.existingTitle = item.title
                m.existingPassword = item.password.value
                if let same = options.firstIndex(where: { $0.password == item.password.value }), options.count > 1 {
                    // Keep the vault's password chosen unless an export is clearly newer.
                    if options[m.choice].changedAt == nil { m.choice = same }
                }
                m.selected = m.status != .same
            }
            return m
        }
    }
}

extension VaultContents {
    /// Adds new logins and updates existing ones; replaced passwords go into history.
    mutating func applyImport(_ logins: [MergedLogin], category: String, at date: Date = Date()) -> (added: Int, updated: Int) {
        var added = 0, updated = 0
        for m in logins where m.selected {
            let option = m.options[m.choice]
            if let id = m.existingID, let i = otherItems.firstIndex(where: { $0.id == id }) {
                guard m.status == .update else { continue }
                var pw = otherItems[i].password
                if !pw.value.isEmpty {
                    pw.history.insert(SecretHistoryEntry(value: pw.value, recordedAt: date, note: "Before import"), at: 0)
                }
                pw.value = option.password
                pw.changedAt = option.changedAt
                otherItems[i].password = pw
                if otherItems[i].totp.value.isEmpty, !m.totp.isEmpty { otherItems[i].totp.value = m.totp }
                if otherItems[i].notes.isEmpty { otherItems[i].notes = m.notes }
                if otherItems[i].url.isEmpty { otherItems[i].url = m.url }
                otherItems[i].updatedAt = date
                updated += 1
            } else {
                var c = ImportCandidate(title: m.title, url: m.url, username: m.username, password: option.password,
                                        notes: m.notes, totp: m.totp, kind: m.kind)
                c.changedAt = option.changedAt
                otherItems.append(PasswordImporter.makeItem(c, category: category))
                added += 1
            }
        }
        return (added, updated)
    }
}
