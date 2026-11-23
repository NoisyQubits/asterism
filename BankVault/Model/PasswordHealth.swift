import Foundation

// MARK: - Strength

/// Offline password strength check: common passwords, length, character variety, and the
/// patterns people use most (a word plus a year, keyboard runs, repeats, the site's own name).
enum PasswordStrength {
    enum Level: Int, Comparable {
        case veryWeak, weak, fair, good, strong
        var title: String { ["Very Weak", "Weak", "Fair", "Good", "Strong"][rawValue] }
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    struct Result: Equatable {
        var level: Level
        var reason: String?
        var isWeak: Bool { level <= .weak }
    }

    /// Lower-case common passwords and roots, including ones common in India.
    static let common: Set<String> = [
        "123456", "1234567", "12345678", "123456789", "1234567890", "12345", "1234", "111111", "000000", "123123",
        "654321", "666666", "121212", "112233", "123321", "987654321", "159753", "147258369", "11111111", "00000000",
        "password", "passw0rd", "p@ssw0rd", "p@ssword", "pass", "pass123", "password1", "password123", "qwerty",
        "qwerty123", "qwertyuiop", "asdfgh", "asdfghjkl", "zxcvbnm", "1q2w3e4r", "1qaz2wsx", "qazwsx", "abc123",
        "abcd1234", "abcdef", "abcd", "admin", "admin123", "administrator", "root", "welcome", "welcome1", "welcome123",
        "letmein", "login", "master", "hello", "hello123", "iloveyou", "iloveu", "lovely", "love", "loveyou",
        "princess", "sunshine", "monkey", "dragon", "football", "cricket", "baseball", "soccer", "shadow", "superman",
        "batman", "starwars", "pokemon", "freedom", "whatever", "trustno1", "secret", "changeme", "default", "guest",
        "test", "test123", "user", "computer", "internet", "samsung", "google", "facebook", "apple", "india",
        "india123", "india@123", "bharat", "hindustan", "jaihind", "krishna", "radhakrishna", "shiva", "omnamahshivaya",
        "ganesh", "ganesha", "sairam", "omsairam", "jaishreeram", "hanuman", "jaimatadi", "mumbai", "delhi",
        "ahmedabad", "gujarat", "bangalore", "chennai", "kolkata", "pune", "hyderabad", "mother", "father",
        "family", "friends", "sachin", "dhoni", "virat", "rahul", "priya", "pooja", "amit", "neha", "anjali",
        "flower", "angel", "baby", "michael", "jordan", "killer", "summer", "winter", "money", "charlie", "pa$$word",
    ]

    static func evaluate(_ password: String, context: [String] = []) -> Result {
        let pw = password
        let lower = pw.lowercased()
        guard !pw.isEmpty else { return Result(level: .veryWeak, reason: "Empty") }
        if common.contains(lower) { return Result(level: .veryWeak, reason: "One of the most common passwords") }
        if pw.count < 8 { return Result(level: .veryWeak, reason: "Shorter than 8 characters") }

        // Strip trailing digits and symbols: "Krishna@123" → "krishna".
        let core = String(lower.drop(while: { !$0.isLetter }).reversed().drop(while: { !$0.isLetter }).reversed())
        if !core.isEmpty, common.contains(core) {
            return Result(level: .weak, reason: "A common password with numbers or symbols added")
        }
        for word in context.map({ $0.lowercased() }) where word.count >= 4 && lower.contains(word) {
            if pw.count - word.count < 6 { return Result(level: .weak, reason: "Mostly the site's name or your user name") }
        }
        if pw.range(of: #"^[A-Za-z][a-z]{2,11}[^A-Za-z0-9]?\d{0,4}[^A-Za-z0-9]{0,2}$"#, options: .regularExpression) != nil {
            return Result(level: .weak, reason: "A single word with a number or symbol")
        }

        let bits = estimatedBits(pw)
        let level: Level
        switch bits {
        case ..<28: level = .veryWeak
        case ..<40: level = .weak
        case ..<60: level = .fair
        case ..<80: level = .good
        default: level = .strong
        }
        var reason: String?
        if level <= .weak {
            if Set(pw).count <= 3 { reason = "Repeats the same characters" }
            else if pw.allSatisfy(\.isNumber) { reason = "Only numbers" }
            else { reason = "Too predictable" }
        }
        return Result(level: level, reason: reason)
    }

    /// Rough bits: character pool × "effective" length, where repeats, runs (abc, 123, qwe) and
    /// years count for little.
    static func estimatedBits(_ pw: String) -> Double {
        var pool = 0
        if pw.contains(where: \.isLowercase) { pool += 26 }
        if pw.contains(where: \.isUppercase) { pool += 26 }
        if pw.contains(where: \.isNumber) { pool += 10 }
        if pw.contains(where: { !$0.isLetter && !$0.isNumber }) { pool += 33 }
        guard pool > 0 else { return 0 }

        let text = pw.replacingOccurrences(of: #"(19|20)\d{2}"#, with: "§§", options: .regularExpression)
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm", "1234567890"]
        let chars = Array(text.lowercased())
        var effective = 0.0
        for i in chars.indices {
            guard i > 0 else { effective += 1; continue }
            let a = chars[i - 1], b = chars[i]
            let sequential = (a.asciiValue.map { av in b.asciiValue.map { abs(Int($0) - Int(av)) == 1 } ?? false } ?? false)
            let keyboard = rows.contains { $0.contains(String([a, b])) }
            effective += (a == b || sequential || keyboard) ? 0.25 : 1
        }
        // Only the case pattern "Capital first" adds almost nothing.
        return effective * log2(Double(pool))
    }
}

// MARK: - Health report

/// One stored password: an item's, or a bank's net-banking login or transaction password.
struct PasswordEntry: Identifiable, Hashable {
    enum Source: Hashable {
        case item(UUID)
        case bankLogin(bank: UUID, web: UUID)
        case bankTransaction(bank: UUID, web: UUID)
    }

    var source: Source
    var title: String
    var subtitle: String
    var url: String
    var username: String
    var password: String
    var changedAt: Date?
    var target: VaultTarget
    var isBank: Bool
    var category: String

    var id: String {
        switch source {
        case .item(let id): return "item:\(id)"
        case .bankLogin(_, let web): return "web:\(web):login"
        case .bankTransaction(_, let web): return "web:\(web):txn"
        }
    }

    var host: String {
        let raw = url.contains("://") ? url : "https://" + url
        return URL(string: raw)?.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
    }

    /// The standard address that redirects to a site's change-password page (W3C "well-known" URL).
    var changePasswordURL: URL? {
        host.isEmpty ? nil : URL(string: "https://\(host)/.well-known/change-password")
    }

    var websiteURL: URL? {
        guard !url.isEmpty else { return nil }
        return URL(string: url.contains("://") ? url : "https://" + url)
    }

    /// Email and Apple/Google accounts can reset everything else, so fix them first.
    var priority: Int { Self.importance(title: title, url: url, category: category, isBank: isBank) }

    /// 0 email, Apple and Google accounts · 1 banks · 2 payments, shopping, investing, tax · 3 the rest.
    static func importance(title: String, url: String, category: String, isBank: Bool) -> Int {
        let raw = url.contains("://") ? url : "https://" + url
        let host = URL(string: raw)?.host() ?? ""
        let t = "\(title) \(host) \(category)".lowercased()
        if ["gmail", "google", "outlook", "hotmail", "icloud", "apple", "yahoo", "proton", "email", "mail"].contains(where: t.contains) { return 0 }
        if isBank || ["bank", ".bank.in"].contains(where: t.contains) { return 1 }
        if ["pay", "upi", "amazon", "flipkart", "paypal", "phonepe", "paytm", "invest", "zerodha", "groww", "tax", "gov"].contains(where: t.contains) { return 2 }
        return 3
    }
}

struct PasswordHealthReport {
    var entries: [PasswordEntry] = []
    /// Groups of two or more entries sharing a password, biggest first.
    var reused: [[PasswordEntry]] = []
    var weak: [String: PasswordStrength.Result] = [:]
    var old: Set<String> = []
    var ignored: Set<String> = []

    static let oldAfterDays = 365

    func reuseCount(_ e: PasswordEntry) -> Int {
        reused.first { $0.contains { $0.id == e.id } }?.count ?? 0
    }

    func issues(_ e: PasswordEntry) -> (reused: Int, weak: PasswordStrength.Result?, old: Bool) {
        (reuseCount(e), weak[e.id], old.contains(e.id))
    }

    func hasIssue(_ e: PasswordEntry) -> Bool {
        let i = issues(e)
        return i.reused > 0 || i.weak != nil || i.old
    }

    /// Entries with any issue, not ignored, most urgent first.
    var needingAttention: [PasswordEntry] {
        entries.filter { !ignored.contains($0.id) && hasIssue($0) }.sorted {
            ($0.priority, -reuseCount($0), $0.title.lowercased()) < ($1.priority, -reuseCount($1), $1.title.lowercased())
        }
    }

    static func make(_ c: VaultContents, now: Date = Date()) -> PasswordHealthReport {
        var r = PasswordHealthReport()
        r.ignored = c.healthIgnored
        for item in c.otherItems where item.kind.isLogin && !item.password.value.isEmpty {
            r.entries.append(PasswordEntry(source: .item(item.id), title: item.title.isEmpty ? "Untitled" : item.title,
                                           subtitle: item.username, url: item.url, username: item.username,
                                           password: item.password.value, changedAt: item.password.changedAt,
                                           target: .other(item.id), isBank: false, category: item.category))
        }
        for bank in c.banks {
            for web in bank.webAccess {
                let name = bank.name.isEmpty ? "Bank" : bank.name
                if !web.password.value.isEmpty {
                    r.entries.append(PasswordEntry(source: .bankLogin(bank: bank.id, web: web.id), title: name,
                                                   subtitle: "\(web.label) login", url: web.loginURL, username: web.userId,
                                                   password: web.password.value, changedAt: web.password.changedAt,
                                                   target: .bank(bank.id), isBank: true, category: "Bank"))
                }
                if !web.transactionPassword.value.isEmpty {
                    r.entries.append(PasswordEntry(source: .bankTransaction(bank: bank.id, web: web.id), title: name,
                                                   subtitle: "\(web.label) transaction password", url: web.loginURL,
                                                   username: web.userId, password: web.transactionPassword.value,
                                                   changedAt: web.transactionPassword.changedAt,
                                                   target: .bank(bank.id), isBank: true, category: "Bank"))
                }
            }
        }

        let active = r.entries.filter { !r.ignored.contains($0.id) }
        r.reused = Dictionary(grouping: active, by: \.password).values
            .filter { $0.count > 1 }
            .map { $0.sorted { $0.title.lowercased() < $1.title.lowercased() } }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0[0].title.lowercased() < $1[0].title.lowercased() }
        for e in r.entries {
            let context = [e.username.split(separator: "@").first.map(String.init) ?? "", e.title, e.host.split(separator: ".").first.map(String.init) ?? ""]
            let s = PasswordStrength.evaluate(e.password, context: context)
            if s.isWeak { r.weak[e.id] = s }
            if let changed = e.changedAt, now.timeIntervalSince(changed) > Double(oldAfterDays) * 86_400 { r.old.insert(e.id) }
        }
        return r
    }
}

extension VaultContents {
    /// Saves a new password for an entry; the old one is always kept in that field's history.
    mutating func changePassword(_ source: PasswordEntry.Source, to new: String, at date: Date = Date()) {
        func apply(_ s: inout SecretValue) {
            if !s.value.isEmpty, s.value != new {
                s.history.insert(SecretHistoryEntry(value: s.value, recordedAt: date, note: "Before password change"), at: 0)
            }
            s.value = new
            s.changedAt = date
        }
        switch source {
        case .item(let id):
            guard let i = otherItems.firstIndex(where: { $0.id == id }) else { return }
            apply(&otherItems[i].password)
            otherItems[i].updatedAt = date
        case .bankLogin(let bankID, let webID), .bankTransaction(let bankID, let webID):
            guard let b = banks.firstIndex(where: { $0.id == bankID }),
                  let w = banks[b].webAccess.firstIndex(where: { $0.id == webID }) else { return }
            if case .bankLogin = source { apply(&banks[b].webAccess[w].password) }
            else { apply(&banks[b].webAccess[w].transactionPassword) }
            banks[b].updatedAt = date
        }
    }
}
