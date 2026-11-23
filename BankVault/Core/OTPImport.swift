import Foundation

/// One authenticator account read from an export: Google Authenticator's transfer QR,
/// an otpauth:// link, or an Aegis / 2FAS backup file.
struct OTPAccount: Identifiable, Hashable {
    var id = UUID()
    var issuer = ""
    var name = ""
    var secret = Data()
    var algorithm = "SHA1"
    var digits = 6
    var period = 30
    var isCounterBased = false

    var displayIssuer: String { issuer.isEmpty ? (name.isEmpty ? "Account" : name) : issuer }

    /// The otpauth:// link stored in an item's 2FA Secret field.
    var uri: String {
        let label = issuer.isEmpty ? name : (name.isEmpty ? issuer : "\(issuer):\(name)")
        var c = URLComponents()
        c.scheme = "otpauth"
        c.host = "totp"
        c.path = "/" + label
        var items = [URLQueryItem(name: "secret", value: OTPImport.base32Encode(secret))]
        if !issuer.isEmpty { items.append(URLQueryItem(name: "issuer", value: issuer)) }
        if algorithm != "SHA1" { items.append(URLQueryItem(name: "algorithm", value: algorithm)) }
        if digits != 6 { items.append(URLQueryItem(name: "digits", value: String(digits))) }
        if period != 30 { items.append(URLQueryItem(name: "period", value: String(period))) }
        c.queryItems = items
        return c.string ?? ""
    }

    var totp: TOTP? { TOTP(uri) }
}

struct OTPImportResult {
    var accounts: [OTPAccount] = []
    /// Counter-based (HOTP) accounts found; they can't be shown as time codes.
    var skippedCounterBased = 0
    /// Google Authenticator splits big transfers over several QR codes.
    var googleBatch: (index: Int, size: Int)?
    var problem: String?
}

enum OTPImport {
    /// Reads every account it can find in the text: links, Google transfer links or backup JSON.
    static func parse(_ text: String) -> OTPImportResult {
        var result = OTPImportResult()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return result }

        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            parseJSON(json, into: &result)
            return result
        }

        for link in matches(of: #"otpauth-migration://[^\s"'<>]+"#, in: trimmed) {
            parseMigration(link, into: &result)
        }
        for link in matches(of: #"otpauth://[^\s"'<>]+"#, in: trimmed) {
            if let account = parseURI(link) { add(account, to: &result) }
            else if link.lowercased().hasPrefix("otpauth://hotp") { result.skippedCounterBased += 1 }
        }
        return result
    }

    // MARK: otpauth://

    static func parseURI(_ link: String) -> OTPAccount? {
        guard let c = URLComponents(string: link), c.scheme?.lowercased() == "otpauth",
              c.host?.lowercased() == "totp" else { return nil }
        let items = c.queryItems ?? []
        func q(_ key: String) -> String? { items.first { $0.name.lowercased() == key }?.value }
        guard let secretText = q("secret"), let secret = TOTP.base32Decode(secretText) else { return nil }
        var a = OTPAccount(secret: secret)
        let label = String(c.path.dropFirst())
        if let colon = label.firstIndex(of: ":") {
            a.issuer = String(label[..<colon]).trimmingCharacters(in: .whitespaces)
            a.name = String(label[label.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        } else {
            a.name = label
        }
        if let issuer = q("issuer"), !issuer.isEmpty { a.issuer = issuer }
        a.algorithm = normalizeAlgorithm(q("algorithm") ?? "")
        a.digits = Int(q("digits") ?? "").map { min(max($0, 6), 8) } ?? 6
        a.period = Int(q("period") ?? "").map { max($0, 1) } ?? 30
        return a
    }

    // MARK: Google Authenticator transfer

    /// `otpauth-migration://offline?data=<base64 protobuf>`, shown by Google Authenticator's
    /// "Transfer accounts → Export accounts".
    static func parseMigration(_ link: String, into result: inout OTPImportResult) {
        guard let c = URLComponents(string: link),
              var b64 = c.queryItems?.first(where: { $0.name == "data" })?.value else {
            result.problem = "This Google Authenticator code couldn't be read."
            return
        }
        b64 = b64.replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64) else {
            result.problem = "This Google Authenticator code couldn't be read."
            return
        }
        var batchSize = 0, batchIndex = 0
        for field in Protobuf.fields(data) {
            switch (field.number, field.value) {
            case (1, .bytes(let entry)):
                var a = OTPAccount()
                var hotp = false
                for f in Protobuf.fields(entry) {
                    switch (f.number, f.value) {
                    case (1, .bytes(let s)): a.secret = s
                    case (2, .bytes(let s)): a.name = String(decoding: s, as: UTF8.self)
                    case (3, .bytes(let s)): a.issuer = String(decoding: s, as: UTF8.self)
                    case (4, .varint(let v)): a.algorithm = [2: "SHA256", 3: "SHA512"][v] ?? "SHA1"
                    case (5, .varint(let v)): a.digits = v == 2 ? 8 : 6
                    case (6, .varint(let v)): hotp = v == 1
                    default: break
                    }
                }
                // Names are often "Issuer:account".
                if let colon = a.name.firstIndex(of: ":") {
                    let prefix = String(a.name[..<colon]).trimmingCharacters(in: .whitespaces)
                    if a.issuer.isEmpty || a.issuer.caseInsensitiveCompare(prefix) == .orderedSame {
                        a.issuer = prefix
                        a.name = String(a.name[a.name.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    }
                }
                if hotp { result.skippedCounterBased += 1 }
                else if !a.secret.isEmpty { add(a, to: &result) }
            case (3, .varint(let v)): batchSize = Int(v)
            case (4, .varint(let v)): batchIndex = Int(v)
            default: break
            }
        }
        if batchSize > 1 { result.googleBatch = (batchIndex + 1, batchSize) }
    }

    // MARK: Backup files

    private static func parseJSON(_ json: [String: Any], into result: inout OTPImportResult) {
        // Aegis: {"db": {"entries": [...]}}; an encrypted vault has "db" as a string.
        if let db = json["db"] {
            guard let db = db as? [String: Any], let entries = db["entries"] as? [[String: Any]] else {
                result.problem = "This Aegis backup is encrypted. In Aegis, export again with encryption turned off."
                return
            }
            for e in entries {
                let info = e["info"] as? [String: Any] ?? [:]
                guard (e["type"] as? String ?? "totp").lowercased() == "totp" else { result.skippedCounterBased += 1; continue }
                guard let secret = (info["secret"] as? String).flatMap(TOTP.base32Decode) else { continue }
                add(OTPAccount(issuer: e["issuer"] as? String ?? "", name: e["name"] as? String ?? "", secret: secret,
                               algorithm: normalizeAlgorithm(info["algo"] as? String ?? ""),
                               digits: info["digits"] as? Int ?? 6, period: info["period"] as? Int ?? 30), to: &result)
            }
            return
        }
        // 2FAS: {"services": [...]}; with a password the list is in "servicesEncrypted".
        if let services = json["services"] as? [[String: Any]] {
            if services.isEmpty, json["servicesEncrypted"] != nil {
                result.problem = "This 2FAS backup is password-protected. In 2FAS, export again without a password."
                return
            }
            for s in services {
                let otp = s["otp"] as? [String: Any] ?? [:]
                guard (otp["tokenType"] as? String ?? "TOTP").uppercased() == "TOTP" else { result.skippedCounterBased += 1; continue }
                guard let secret = (s["secret"] as? String).flatMap(TOTP.base32Decode) else { continue }
                let issuer = (otp["issuer"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (s["name"] as? String ?? "")
                add(OTPAccount(issuer: issuer, name: otp["account"] as? String ?? "", secret: secret,
                               algorithm: normalizeAlgorithm(otp["algorithm"] as? String ?? ""),
                               digits: otp["digits"] as? Int ?? 6, period: otp["period"] as? Int ?? 30), to: &result)
            }
            return
        }
        // Anything else (e.g. Bitwarden JSON): pick up embedded otpauth:// links.
        if let data = try? JSONSerialization.data(withJSONObject: json),
           let text = String(data: data, encoding: .utf8)?.replacingOccurrences(of: "\\/", with: "/") {
            for link in matches(of: #"otpauth://[^\s"'<>]+"#, in: text) {
                if let a = parseURI(link) { add(a, to: &result) }
            }
        }
        if result.accounts.isEmpty { result.problem = "No authenticator accounts found in this file." }
    }

    // MARK: Helpers

    private static func add(_ account: OTPAccount, to result: inout OTPImportResult) {
        guard !result.accounts.contains(where: { $0.secret == account.secret }) else { return }
        result.accounts.append(account)
    }

    private static func normalizeAlgorithm(_ raw: String) -> String {
        switch raw.uppercased().replacingOccurrences(of: "-", with: "") {
        case "SHA256": return "SHA256"
        case "SHA512": return "SHA512"
        default: return "SHA1"
        }
    }

    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    static func base32Encode(_ data: Data) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var out = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[Int((buffer >> UInt32(bits)) & 31)])
            }
        }
        if bits > 0 { out.append(alphabet[Int((buffer << UInt32(5 - bits)) & 31)]) }
        return out
    }

    /// The 2FA secret of an item, normalised for comparing ("same account already in the vault").
    static func secret(of totpField: String) -> Data? {
        let t = totpField.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("otpauth://") {
            return URLComponents(string: t)?.queryItems?.first { $0.name.lowercased() == "secret" }?.value.flatMap(TOTP.base32Decode)
        }
        return TOTP.base32Decode(t)
    }
}

/// Just enough protocol-buffer reading for Google Authenticator's transfer payload.
enum Protobuf {
    enum Value {
        case varint(UInt64)
        case bytes(Data)
    }

    struct Field {
        let number: Int
        let value: Value
    }

    static func fields(_ data: Data) -> [Field] {
        let b = [UInt8](data)
        var i = 0
        var out: [Field] = []
        func varint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while i < b.count, shift < 64 {
                let byte = b[i]
                i += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        while i < b.count {
            guard let key = varint() else { break }
            let number = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let v = varint() else { return out }
                out.append(Field(number: number, value: .varint(v)))
            case 2:
                guard let len = varint(), len <= UInt64(b.count - i) else { return out }
                out.append(Field(number: number, value: .bytes(Data(b[i..<(i + Int(len))]))))
                i += Int(len)
            case 1: i += 8
            case 5: i += 4
            default: return out
            }
        }
        return out
    }
}

// MARK: - Matching to vault items

extension OTPImport {
    /// Where an imported account should go.
    enum Target: Hashable {
        case newItem
        case item(UUID)
    }

    /// The item already holding this secret, if any.
    static func duplicate(of account: OTPAccount, in items: [OtherItem]) -> OtherItem? {
        items.first { !$0.totp.value.isEmpty && secret(of: $0.totp.value) == account.secret }
    }

    /// How an authenticator account relates to the vault, so you can tell what's safe to remove from the phone.
    enum Status: Hashable {
        /// This exact code is already saved in the item.
        case saved(UUID)
        /// The item looks like the same account but holds a different code: one of the two is stale.
        case differentCode(UUID)
        /// The vault has this login, without this code.
        case missing(UUID)
        /// Nothing in the vault looks like this account. It may be an old or closed account.
        case noLogin

        var itemID: UUID? {
            switch self {
            case .saved(let id), .differentCode(let id), .missing(let id): id
            case .noLogin: nil
            }
        }
    }

    static func status(of account: OTPAccount, in items: [OtherItem]) -> Status {
        if let dup = duplicate(of: account, in: items) { return .saved(dup.id) }
        guard let best = candidates(for: account, in: items).first else { return .noLogin }
        return best.totp.value.isEmpty ? .missing(best.id) : .differentCode(best.id)
    }

    /// Same site and user name. Two phone entries with the same key usually mean an old code was never deleted.
    static func accountKey(_ account: OTPAccount) -> String {
        squash(account.issuer.isEmpty ? account.name : account.issuer) + "|" + account.name.lowercased()
    }

    /// Items that look like the same account: issuer matches the title or website,
    /// best first (same user name, then no 2FA yet).
    static func candidates(for account: OTPAccount, in items: [OtherItem]) -> [OtherItem] {
        let issuer = squash(account.issuer.isEmpty ? account.name : account.issuer)
        guard issuer.count >= 2 else { return [] }
        let name = account.name.lowercased()
        func score(_ item: OtherItem) -> Int? {
            let title = squash(item.title), host = squash(item.host)
            guard title.contains(issuer) || issuer.contains(title.isEmpty ? "\u{0}" : title)
                    || (!host.isEmpty && host.contains(issuer)) else { return nil }
            var s = 1
            if !name.isEmpty, item.username.lowercased() == name { s += 4 }
            if item.totp.value.isEmpty { s += 2 }
            if title == issuer { s += 1 }
            return s
        }
        return items.compactMap { item in score(item).map { (item, $0) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    private static func squash(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// A new Passwords & PINs item holding just the 2FA code.
    static func makeItem(_ account: OTPAccount) -> OtherItem {
        var item = OtherItem(kind: .website)
        item.title = account.displayIssuer
        item.username = account.issuer.isEmpty ? "" : account.name
        item.totp = SecretValue(account.uri)
        return item
    }
}
