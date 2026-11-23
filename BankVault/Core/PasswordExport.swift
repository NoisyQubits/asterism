import Foundation

/// Builds CSV files that Apple Passwords (iCloud Keychain) and Chrome / Google Password Manager import.
enum PasswordExport {
    enum Format: String, CaseIterable, Identifiable {
        case apple, chrome
        var id: String { rawValue }
        var title: String { self == .apple ? "Apple Passwords (iCloud)" : "Chrome & Google" }
        var fileName: String { self == .apple ? "Passwords for Apple" : "Passwords for Chrome" }
    }

    struct Login: Identifiable, Hashable {
        enum Source: Hashable { case item(UUID), bank(UUID, UUID) }
        let source: Source
        var id: Source { source }
        var title: String
        var url: String
        var username: String
        var password: String
        var notes: String
        var otpauth: String
        var group: String
        /// Both Apple and Chrome skip rows without a web address.
        var hasWebsite: Bool { !url.isEmpty }
    }

    /// Every saved login with a password: website and app items, plus banks' net banking logins.
    static func logins(_ c: VaultContents) -> [Login] {
        var out: [Login] = []
        for item in c.otherItems where item.kind != .pin && item.kind.isLogin && !item.password.value.isEmpty {
            let title = item.title.isEmpty ? item.host : item.title
            out.append(Login(source: .item(item.id), title: title, url: webURL(item.url),
                             username: item.username, password: item.password.value, notes: item.notes,
                             otpauth: otpauth(item.totp.value, title: title, username: item.username),
                             group: item.category.isEmpty ? item.kind.title : item.category))
        }
        for bank in c.banks {
            let name = bank.name.isEmpty ? bank.nickname : bank.name
            for w in bank.webAccess where !w.password.value.isEmpty {
                out.append(Login(source: .bank(bank.id, w.id),
                                 title: bank.webAccess.count > 1 ? "\(name) \(w.label)" : name,
                                 url: webURL(w.loginURL), username: w.userId, password: w.password.value,
                                 notes: w.notes, otpauth: "", group: "Banks"))
            }
        }
        return out.sorted { ($0.group, $0.title.lowercased()) < ($1.group, $1.title.lowercased()) }
    }

    /// A full http(s) address, or empty when there's no usable one.
    static func webURL(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        let full = s.contains("://") ? s : "https://\(s)"
        guard let u = URL(string: full), let scheme = u.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = u.host(), host.contains(".") || host == "localhost"
        else { return "" }
        return full
    }

    static func otpauth(_ raw: String, title: String, username: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if s.lowercased().hasPrefix("otpauth://") { return s }
        guard TOTP(s) != nil else { return "" }
        let secret = s.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let enc = { (t: String) in t.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(.init(charactersIn: ":/?&="))) ?? t }
        let label = username.isEmpty ? enc(title) : "\(enc(title)):\(enc(username))"
        return "otpauth://totp/\(label)?secret=\(secret)&issuer=\(enc(title))"
    }

    /// Apple: Title,URL,Username,Password,Notes,OTPAuth. Chrome/Google: name,url,username,password,note.
    static func csv(_ logins: [Login], format: Format, notes: Bool, codes: Bool) -> String {
        func field(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines: [String]
        switch format {
        case .apple:
            lines = ["Title,URL,Username,Password,Notes,OTPAuth"]
            for l in logins {
                lines.append([l.title, l.url, l.username, l.password, notes ? l.notes : "", codes ? l.otpauth : ""]
                    .map(field).joined(separator: ","))
            }
        case .chrome:
            lines = ["name,url,username,password,note"]
            for l in logins {
                lines.append([l.title, l.url, l.username, l.password, notes ? l.notes : ""].map(field).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
