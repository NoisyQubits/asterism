import Foundation

/// What kind of value was copied, for grouping on the dashboard.
enum UsageKind: String, Codable, CaseIterable {
    case secret       // passwords, PINs, card numbers, CVVs
    case code         // authenticator (2FA) codes
    case backupCode   // one-time backup codes
    case detail       // user names, emails, account numbers and other plain fields

    var title: String {
        switch self {
        case .secret: return "Passwords & PINs"
        case .code: return "2FA Codes"
        case .backupCode: return "Backup Codes"
        case .detail: return "Details"
        }
    }

    var symbol: String {
        switch self {
        case .secret: return "key.fill"
        case .code: return "lock.badge.clock.fill"
        case .backupCode: return "list.number"
        case .detail: return "text.alignleft"
        }
    }

    /// Best guess from the field's name when the caller doesn't say.
    static func infer(field: String, sensitive: Bool) -> UsageKind {
        let f = field.lowercased()
        if f.contains("backup") { return .backupCode }
        if sensitive && (f == "code" || f.hasSuffix(" code") || f.contains("2fa") || f.contains("otp")) { return .code }
        return sensitive ? .secret : .detail
    }
}

/// One copy: which entry, which field, when. Never the copied value itself.
struct UsageEvent: Codable, Hashable {
    var target: String
    var field: String
    var kind: UsageKind
    var at = Date()

    init(target: String, field: String, kind: UsageKind, at: Date = Date()) {
        self.target = target; self.field = field; self.kind = kind; self.at = at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        target = try c.decode(.target, default: "")
        field = try c.decode(.field, default: "")
        kind = (try? c.decode(UsageKind.self, forKey: .kind)) ?? .detail
        at = try c.decode(.at, default: Date())
    }
}

/// Copies of one field of one entry, totalled.
struct UsageStat: Identifiable, Hashable {
    let target: VaultTarget
    let field: String
    let kind: UsageKind
    var count: Int
    var last: Date
    var id: String { target.key + "|" + field }
}

/// Copies of one entry, all fields together.
struct EntryUsage: Identifiable, Hashable {
    let target: VaultTarget
    var count: Int
    var last: Date
    /// Field → copies, most copied first.
    var fields: [(name: String, count: Int)]
    var id: String { target.key }

    static func == (a: EntryUsage, b: EntryUsage) -> Bool { a.id == b.id && a.count == b.count && a.last == b.last }
    func hash(into h: inout Hasher) { h.combine(id); h.combine(count) }
}

extension VaultContents {
    /// Oldest events are dropped beyond this; enough for years of normal use.
    static let usageLimit = 20_000

    mutating func recordUse(_ target: VaultTarget, field: String, kind: UsageKind, at date: Date = Date()) {
        usage.append(UsageEvent(target: target.key, field: field, kind: kind, at: date))
        if usage.count > Self.usageLimit { usage.removeFirst(usage.count - Self.usageLimit) }
    }

    func title(of target: VaultTarget) -> String {
        switch target {
        case .bank(let id): return banks.first { $0.id == id }?.name ?? "Bank"
        case .card(let id): return cards.first { $0.id == id }?.displayName ?? "Card"
        case .other(let id): return otherItems.first { $0.id == id }?.title ?? "Item"
        case .document(let id): return documents.first { $0.id == id }?.displayName ?? "Document"
        case .profile: return profile.name.isEmpty ? "Profile" : profile.name
        }
    }

    private func liveEvents(since: Date?, kinds: Set<UsageKind>?) -> [(VaultTarget, UsageEvent)] {
        usage.compactMap { e in
            if let since, e.at < since { return nil }
            if let kinds, !kinds.contains(e.kind) { return nil }
            guard let t = VaultTarget(key: e.target), exists(t) else { return nil }
            return (t, e)
        }
    }

    /// Per field, most copied first.
    func usageStats(since: Date? = nil, kinds: Set<UsageKind>? = nil) -> [UsageStat] {
        var stats: [String: UsageStat] = [:]
        for (t, e) in liveEvents(since: since, kinds: kinds) {
            let key = e.target + "|" + e.field
            if var s = stats[key] {
                s.count += 1; s.last = max(s.last, e.at); stats[key] = s
            } else {
                stats[key] = UsageStat(target: t, field: e.field, kind: e.kind, count: 1, last: e.at)
            }
        }
        return stats.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last }
    }

    /// Per entry, most copied first.
    func entryUsage(since: Date? = nil) -> [EntryUsage] {
        var byEntry: [String: (VaultTarget, Int, Date, [String: Int])] = [:]
        for (t, e) in liveEvents(since: since, kinds: nil) {
            var v = byEntry[e.target] ?? (t, 0, e.at, [:])
            v.1 += 1; v.2 = max(v.2, e.at); v.3[e.field, default: 0] += 1
            byEntry[e.target] = v
        }
        return byEntry.values.map { t, n, last, fields in
            EntryUsage(target: t, count: n, last: last,
                       fields: fields.sorted { $0.value > $1.value }.map { (name: $0.key, count: $0.value) })
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last }
    }

    /// Latest copies first.
    func recentUses(limit: Int) -> [(target: VaultTarget, event: UsageEvent)] {
        var out: [(target: VaultTarget, event: UsageEvent)] = []
        for e in usage.reversed() {
            guard let t = VaultTarget(key: e.target), exists(t) else { continue }
            out.append((t, e))
            if out.count == limit { break }
        }
        return out
    }

    /// Copies per day for the last `days` days, oldest first (days with none included).
    func dailyUses(days: Int, now: Date = Date(), calendar: Calendar = .current) -> [(day: Date, count: Int)] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        var counts: [Date: Int] = [:]
        for e in usage where e.at >= start { counts[calendar.startOfDay(for: e.at), default: 0] += 1 }
        return (0..<days).compactMap { i in
            calendar.date(byAdding: .day, value: i, to: start).map { (day: $0, count: counts[$0] ?? 0) }
        }
    }

    func useCount(since: Date) -> Int { usage.reduce(0) { $0 + ($1.at >= since ? 1 : 0) } }

    /// Copies of one entry: total and last time.
    func usage(of target: VaultTarget) -> (count: Int, last: Date?) {
        let key = target.key
        var n = 0, last: Date?
        for e in usage where e.target == key { n += 1; last = e.at }
        return (n, last)
    }
}
