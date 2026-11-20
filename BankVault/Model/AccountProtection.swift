import Foundation

/// How an account's two-step verification works, when Asterism can't tell from what's saved
/// (it only sees authenticator secrets, passkeys and backup codes).
enum TwoFactorMethod: String, Codable, CaseIterable, Identifiable {
    case sms, otherApp, securityKey, notOffered
    var id: String { rawValue }

    var title: String {
        switch self {
        case .sms: return "Codes by SMS or Email"
        case .otherApp: return "Another Authenticator App"
        case .securityKey: return "Security Key or Passkey"
        case .notOffered: return "Site Doesn't Offer 2FA"
        }
    }

    var icon: String {
        switch self {
        case .sms: return "message"
        case .otherApp: return "lock.iphone"
        case .securityKey: return "key.horizontal"
        case .notOffered: return "minus.circle"
        }
    }

    /// These come with backup codes worth saving.
    var usesBackupCodes: Bool { self == .otherApp || self == .securityKey }
}

/// Something that could lock the owner out of an important account.
struct ProtectionIssue: Identifiable, Hashable {
    enum Kind: Hashable {
        case noTwoFactor
        case noBackupCodes
        case fewBackupCodes(Int)
        case noRecovery

        var key: String {
            switch self {
            case .noTwoFactor: return "no2fa"
            case .noBackupCodes, .fewBackupCodes: return "codes"
            case .noRecovery: return "recovery"
            }
        }
    }

    var itemID: UUID
    var title: String
    var username: String
    var kind: Kind
    var priority: Int

    /// Stable, so "ignore" survives edits. Shares `healthIgnored` with password checks.
    var id: String { "protect:\(kind.key):\(itemID)" }
}

struct ProtectionReport {
    var issues: [ProtectionIssue] = []
    /// Important accounts checked (email, Apple/Google, banks' sites, payments, investing, tax).
    var importantCount = 0
    var protectedCount = 0

    static func make(_ c: VaultContents) -> ProtectionReport {
        var r = ProtectionReport()
        for item in c.otherItems where item.kind == .website || item.kind == .app {
            guard !item.password.value.isEmpty || !item.url.isEmpty || TOTP(item.totp.value) != nil else { continue }
            let priority = PasswordEntry.importance(title: item.title, url: item.url, category: item.category, isBank: false)
            let note = c.twoFactorNotes[item.id.uuidString]
            let hasApp = TOTP(item.totp.value) != nil
            let hasPasskey = !item.passkeyLocation.isEmpty
            let protected = hasApp || hasPasskey || (note != nil && note != .notOffered)
            let important = priority <= 2
            if important {
                r.importantCount += 1
                if protected || note == .notOffered { r.protectedCount += 1 }
            }
            func add(_ kind: ProtectionIssue.Kind) {
                r.issues.append(ProtectionIssue(itemID: item.id, title: item.title.isEmpty ? "Untitled" : item.title,
                                                username: item.username, kind: kind, priority: priority))
            }
            if important, !protected, note != .notOffered { add(.noTwoFactor) }
            // An authenticator or key without backup codes means a lost phone locks you out.
            if hasApp || note?.usesBackupCodes == true {
                let left = item.unusedBackupCodes.count
                if item.backupCodes.isEmpty { add(.noBackupCodes) } else if left <= 2 { add(.fewBackupCodes(left)) }
            }
            // Email can reset everything else, so its own recovery phone/email must be on record.
            if priority == 0, item.recoveryInfo.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add(.noRecovery) }
        }
        r.issues.sort { ($0.priority, $0.title.lowercased(), $0.kind.key) < ($1.priority, $1.title.lowercased(), $1.kind.key) }
        return r
    }

    func active(ignoring ignored: Set<String>) -> [ProtectionIssue] { issues.filter { !ignored.contains($0.id) } }
}

/// Where to turn on two-step verification for well-known accounts.
enum TwoFactorLinks {
    static let pages: [String: String] = [
        "google.com": "https://myaccount.google.com/signinoptions/twosv",
        "gmail.com": "https://myaccount.google.com/signinoptions/twosv",
        "youtube.com": "https://myaccount.google.com/signinoptions/twosv",
        "apple.com": "https://account.apple.com/account/manage",
        "icloud.com": "https://account.apple.com/account/manage",
        "microsoft.com": "https://account.microsoft.com/security",
        "live.com": "https://account.microsoft.com/security",
        "outlook.com": "https://account.microsoft.com/security",
        "hotmail.com": "https://account.microsoft.com/security",
        "github.com": "https://github.com/settings/security",
        "amazon.in": "https://www.amazon.in/a/settings/approval",
        "amazon.com": "https://www.amazon.com/a/settings/approval",
        "facebook.com": "https://accountscenter.facebook.com/password_and_security/two_factor",
        "instagram.com": "https://accountscenter.instagram.com/password_and_security/two_factor",
        "x.com": "https://x.com/settings/account/login_verification",
        "twitter.com": "https://x.com/settings/account/login_verification",
        "linkedin.com": "https://www.linkedin.com/mypreferences/d/two-step-verification",
        "yahoo.com": "https://login.yahoo.com/myaccount/security/",
        "dropbox.com": "https://www.dropbox.com/account/security",
        "paypal.com": "https://www.paypal.com/myaccount/security/",
        "proton.me": "https://account.proton.me/u/0/mail/account-password",
    ]

    static func page(for url: String) -> URL? {
        let site = BrowserSite.iconSite(of: url)
        if let known = pages[site] { return URL(string: known) }
        guard !url.isEmpty else { return nil }
        return URL(string: url.contains("://") ? url : "https://" + url)
    }
}
