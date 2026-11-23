import Foundation

// Everything in this file lives only inside the encrypted payload.

// MARK: - Secrets

struct SecretHistoryEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    var value: String
    var recordedAt = Date()
    var note = ""
}

/// A secret value with opt-in history (spec §4.4: history is opt-in per field).
struct SecretValue: Codable, Hashable {
    var value = ""
    var keepHistory = false
    var history: [SecretHistoryEntry] = []
    /// When the value last changed, if known (imports from most apps don't say).
    var changedAt: Date?

    init(_ value: String = "", keepHistory: Bool = false) {
        self.value = value
        self.keepHistory = keepHistory
    }

    /// Called when an edit is saved: if history is enabled and the value changed, archive the old value.
    mutating func carryHistory(from old: SecretValue?) {
        if !value.isEmpty, value != (old?.value ?? "") { changedAt = Date() }
        guard let old, keepHistory, old.value != value, !old.value.isEmpty else { return }
        history.insert(SecretHistoryEntry(value: old.value), at: 0)
    }
}

enum SecretRisk {
    /// Passwords, card numbers.
    case standard
    /// PINs, CVV, security answers, history: re-authentication required by default.
    case high
}

// MARK: - Banks

struct Bank: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var nickname = ""
    var tags: [String] = []
    var notes = ""
    var accounts: [BankAccount] = []
    var webAccess: [WebAccess] = []
    var mobileApps: [MobileAccess] = []
    var securityQuestions: [SecurityQuestion] = []
    var customFields: [CustomField] = []
    var createdAt = Date()
    var updatedAt = Date()

    mutating func carryHistory(from old: Bank) {
        for i in webAccess.indices {
            let o = old.webAccess.first { $0.id == webAccess[i].id }
            webAccess[i].password.carryHistory(from: o?.password)
            webAccess[i].transactionPassword.carryHistory(from: o?.transactionPassword)
        }
        for i in mobileApps.indices {
            let o = old.mobileApps.first { $0.id == mobileApps[i].id }
            mobileApps[i].loginPin.carryHistory(from: o?.loginPin)
            mobileApps[i].transactionPin.carryHistory(from: o?.transactionPin)
        }
        for i in securityQuestions.indices {
            let o = old.securityQuestions.first { $0.id == securityQuestions[i].id }
            securityQuestions[i].answer.carryHistory(from: o?.answer)
        }
        customFields.carryHistory(from: old.customFields)
    }
}

struct BankAccount: Identifiable, Codable, Hashable {
    var id = UUID()
    var accountType = "Savings"
    var holder = ""
    var accountNumber = ""
    var customerId = ""
    var previousCustomerIds = ""
    var branch = ""
    var ifsc = ""
    var micr = ""
    var registeredMobile = ""
    var registeredEmail = ""
    var notes = ""

    var lastFour: String { String(accountNumber.filter(\.isNumber).suffix(4)) }
}

struct WebAccess: Identifiable, Codable, Hashable {
    var id = UUID()
    var label = "Net Banking"
    var loginURL = ""
    var userId = ""
    var password = SecretValue()
    var transactionPassword = SecretValue()
    var notes = ""
}

struct MobileAccess: Identifiable, Codable, Hashable {
    var id = UUID()
    var appName = ""
    var loginId = ""
    var loginPin = SecretValue()
    var transactionPin = SecretValue()
    var notes = ""
}

struct SecurityQuestion: Identifiable, Codable, Hashable {
    var id = UUID()
    var question = ""
    var answer = SecretValue()
}

// MARK: - Custom fields

enum CustomFieldType: String, Codable, CaseIterable, Identifiable {
    case text, secret, date, url, multiline
    var id: String { rawValue }
    var title: String {
        switch self {
        case .text: return "Text"
        case .secret: return "Secret"
        case .date: return "Date"
        case .url: return "URL"
        case .multiline: return "Note"
        }
    }
}

struct CustomField: Identifiable, Codable, Hashable {
    var id = UUID()
    var label = ""
    var type: CustomFieldType = .text
    var value = SecretValue()
}

extension Array where Element == CustomField {
    mutating func carryHistory(from old: [CustomField]) {
        for i in indices where self[i].type == .secret {
            let o = old.first { $0.id == self[i].id }
            self[i].value.carryHistory(from: o?.value)
        }
    }
}

// MARK: - Cards

enum CardKind: String, Codable, CaseIterable, Identifiable {
    case debit, credit
    var id: String { rawValue }
    var title: String { self == .debit ? "Debit Card" : "Credit Card" }
}

struct Card: Identifiable, Codable, Hashable {
    static let networks = ["Visa", "Mastercard", "RuPay", "American Express", "Diners Club", "Discover", "Maestro", "Other"]

    var id = UUID()
    var kind: CardKind = .debit
    var bankId: UUID?
    var issuer = ""
    var nickname = ""
    var network = ""
    var holder = ""
    var number = SecretValue()
    var expiryMonth: Int?
    var expiryYear: Int?
    var cvc = SecretValue()
    var pin = SecretValue()
    var billingCycle = ""
    var notes = ""
    var createdAt = Date()
    var updatedAt = Date()

    var lastFour: String { String(number.value.filter(\.isNumber).suffix(4)) }

    var displayName: String {
        if !nickname.isEmpty { return nickname }
        if !issuer.isEmpty { return "\(issuer) \(kind == .debit ? "Debit" : "Credit")" }
        return kind.title
    }

    var expiryText: String {
        guard let m = expiryMonth, let y = expiryYear else { return "" }
        return String(format: "%02d/%d", m, y)
    }

    mutating func carryHistory(from old: Card) {
        number.carryHistory(from: old.number)
        cvc.carryHistory(from: old.cvc)
        pin.carryHistory(from: old.pin)
    }
}

// MARK: - Passwords & PINs (DigiLocker, app PINs, website logins…)

enum ItemKind: String, Codable, CaseIterable, Identifiable {
    case website, app, pin, apiKey, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .website: return "Website"
        case .app: return "App"
        case .pin: return "PIN only"
        case .apiKey: return "API Key"
        case .other: return "Other"
        }
    }

    var pluralTitle: String {
        switch self {
        case .website: return "Websites"
        case .app: return "Apps"
        case .pin: return "PINs"
        case .apiKey: return "API Keys"
        case .other: return "Other"
        }
    }

    var icon: String {
        switch self {
        case .website: return "globe"
        case .app: return "apps.iphone"
        case .pin: return "circle.grid.3x3.fill"
        case .apiKey: return "chevron.left.forwardslash.chevron.right"
        case .other: return "lock.doc"
        }
    }

    /// Logins people type into a website or app. API keys are secrets for programs, so they are
    /// left out of Password Health, browser exports and the Emergency Kit.
    var isLogin: Bool { self != .apiKey }

    var usernameLabel: String {
        switch self {
        case .app: return "Login ID"
        case .apiKey: return "Key ID"
        default: return "User Name"
        }
    }

    var passwordLabel: String { self == .apiKey ? "Secret Key" : "Password" }
}

struct OtherItem: Identifiable, Codable, Hashable {
    static let suggestedCategories = ["Government", "Investments", "Insurance", "Tax", "Email", "Shopping", "Social", "Utilities", "Work", "Other"]
    static let passkeyLocations = ["Apple Passwords", "Google Password Manager", "Security key (YubiKey etc.)", "Other"]

    var id = UUID()
    var kind: ItemKind = .other
    var category = ""
    var title = ""
    var url = ""
    var username = ""
    var password = SecretValue()
    var pin = SecretValue()
    var recoveryInfo = SecretValue()
    /// otpauth:// URI or base32 secret for 2FA codes.
    var totp = SecretValue()
    /// Where this account's passkey lives. Empty means no passkey. The passkey itself is not stored here.
    var passkeyLocation = ""
    /// API keys: the date to replace the key by (DD/MM/YYYY), for renewal reminders.
    var replaceBy = ""
    /// One-time recovery codes for this account's two-step verification.
    var backupCodes: [BackupCode] = []
    var tags: [String] = []
    var notes = ""
    var customFields: [CustomField] = []
    var createdAt = Date()
    var updatedAt = Date()

    var subtitle: String {
        [category, username].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var host: String {
        URL(string: url)?.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
    }

    mutating func carryHistory(from old: OtherItem) {
        password.carryHistory(from: old.password)
        pin.carryHistory(from: old.pin)
        recoveryInfo.carryHistory(from: old.recoveryInfo)
        customFields.carryHistory(from: old.customFields)
    }
}

extension OtherItem {
    /// Tolerant decoding so vaults saved by older versions (without kind/totp/passkey/tags) still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(.kind, default: .other)
        category = try c.decode(.category, default: "")
        title = try c.decode(.title, default: "")
        url = try c.decode(.url, default: "")
        username = try c.decode(.username, default: "")
        password = try c.decode(.password, default: SecretValue())
        pin = try c.decode(.pin, default: SecretValue())
        recoveryInfo = try c.decode(.recoveryInfo, default: SecretValue())
        totp = try c.decode(.totp, default: SecretValue())
        passkeyLocation = try c.decode(.passkeyLocation, default: "")
        replaceBy = try c.decode(.replaceBy, default: "")
        backupCodes = try c.decode(.backupCodes, default: [])
        tags = try c.decode(.tags, default: [])
        notes = try c.decode(.notes, default: "")
        customFields = try c.decode(.customFields, default: [])
        createdAt = try c.decode(.createdAt, default: Date())
        updatedAt = try c.decode(.updatedAt, default: Date())
    }
}

extension KeyedDecodingContainer {
    func decode<T: Decodable>(_ key: Key, default fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

// MARK: - Vault

struct ActivityEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var date = Date()
    /// Item names and events only. Never secret values.
    var message: String
}

struct VaultContents: Codable, Equatable {
    static let currentSchema = 1

    var schemaVersion = VaultContents.currentSchema
    var banks: [Bank] = []
    var cards: [Card] = []
    var otherItems: [OtherItem] = []
    var documents: [IDDocument] = []
    var profile = Profile()
    var generator = PasswordRecipe()
    /// Password Health entries the owner chose to ignore (`PasswordEntry.id`).
    var healthIgnored: Set<String> = []
    var quickPins = QuickPins()
    /// Website icons by site ("google.com"), fetched on request or chosen by the owner.
    var siteIcons: [String: SiteIcon] = [:]
    /// How 2FA works on accounts where Asterism can't tell (item id → method).
    var twoFactorNotes: [String: TwoFactorMethod] = [:]
    var emergencyKit = EmergencyKitOptions()
    var activity: [ActivityEntry] = []
    /// Every copy from the vault (which entry and field, when): never the value. Powers the dashboard.
    var usage: [UsageEvent] = []

    mutating func log(_ message: String) {
        activity.insert(ActivityEntry(message: message), at: 0)
        if activity.count > 300 { activity.removeLast(activity.count - 300) }
    }

    func bank(_ id: UUID?) -> Bank? {
        guard let id else { return nil }
        return banks.first { $0.id == id }
    }

    var accountCount: Int { banks.reduce(0) { $0 + $1.accounts.count } }

    var historyEntryCount: Int {
        func count(_ fields: [CustomField]) -> Int { fields.reduce(0) { $0 + $1.value.history.count } }
        var total = 0
        for b in banks {
            total += b.webAccess.reduce(0) { $0 + $1.password.history.count + $1.transactionPassword.history.count }
            total += b.mobileApps.reduce(0) { $0 + $1.loginPin.history.count + $1.transactionPin.history.count }
            total += b.securityQuestions.reduce(0) { $0 + $1.answer.history.count }
            total += count(b.customFields)
        }
        for c in cards { total += c.number.history.count + c.cvc.history.count + c.pin.history.count }
        for o in otherItems {
            total += o.password.history.count + o.pin.history.count + o.recoveryInfo.history.count + count(o.customFields)
        }
        for d in documents { total += count(d.customFields) }
        total += count(profile.customFields)
        return total
    }

    mutating func purgeAllHistory() {
        func purge(_ fields: inout [CustomField]) { for i in fields.indices { fields[i].value.history.removeAll() } }
        for b in banks.indices {
            for i in banks[b].webAccess.indices {
                banks[b].webAccess[i].password.history.removeAll()
                banks[b].webAccess[i].transactionPassword.history.removeAll()
            }
            for i in banks[b].mobileApps.indices {
                banks[b].mobileApps[i].loginPin.history.removeAll()
                banks[b].mobileApps[i].transactionPin.history.removeAll()
            }
            for i in banks[b].securityQuestions.indices { banks[b].securityQuestions[i].answer.history.removeAll() }
            purge(&banks[b].customFields)
        }
        for c in cards.indices {
            cards[c].number.history.removeAll()
            cards[c].cvc.history.removeAll()
            cards[c].pin.history.removeAll()
        }
        for o in otherItems.indices {
            otherItems[o].password.history.removeAll()
            otherItems[o].pin.history.removeAll()
            otherItems[o].recoveryInfo.history.removeAll()
            purge(&otherItems[o].customFields)
        }
        for d in documents.indices { purge(&documents[d].customFields) }
        purge(&profile.customFields)
    }
}

extension VaultContents {
    /// Tolerant decoding: vaults saved before a collection existed (e.g. documents) still open.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        schemaVersion = try c.decode(.schemaVersion, default: VaultContents.currentSchema)
        banks = try c.decode(.banks, default: [])
        cards = try c.decode(.cards, default: [])
        otherItems = try c.decode(.otherItems, default: [])
        documents = try c.decode(.documents, default: [])
        profile = try c.decode(.profile, default: Profile())
        generator = try c.decode(.generator, default: PasswordRecipe())
        healthIgnored = try c.decode(.healthIgnored, default: [])
        quickPins = try c.decode(.quickPins, default: QuickPins())
        siteIcons = try c.decode(.siteIcons, default: [:])
        twoFactorNotes = try c.decode(.twoFactorNotes, default: [:])
        emergencyKit = try c.decode(.emergencyKit, default: EmergencyKitOptions())
        activity = try c.decode(.activity, default: [])
        usage = try c.decode(.usage, default: [])
    }
}
