import Foundation

/// Exports 2FA secrets so another authenticator app can take them over:
/// one otpauth:// QR per account (any app), Google Authenticator transfer QRs, or a text file of links.
enum OTPExport {
    struct Entry: Identifiable, Hashable {
        let itemID: UUID
        var id: UUID { itemID }
        var account: OTPAccount
        var group: String
        /// Google Authenticator only does 30-second codes.
        var googleCompatible: Bool { account.period == 30 }
    }

    static func entries(_ c: VaultContents) -> [Entry] {
        c.otherItems.compactMap { item -> Entry? in
            let raw = item.totp.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return nil }
            var a: OTPAccount
            if raw.lowercased().hasPrefix("otpauth://") {
                guard let parsed = OTPImport.parseURI(raw) else { return nil }
                a = parsed
            } else {
                guard let secret = TOTP.base32Decode(raw), !secret.isEmpty else { return nil }
                a = OTPAccount(secret: secret)
            }
            if a.issuer.isEmpty { a.issuer = item.title.isEmpty ? item.host : item.title }
            if a.name.isEmpty { a.name = item.username }
            return Entry(itemID: item.id, account: a, group: item.category.isEmpty ? item.kind.title : item.category)
        }
        .sorted { $0.account.displayIssuer.lowercased() < $1.account.displayIssuer.lowercased() }
    }

    /// Plain text, one otpauth:// link per line: 2FAS, Aegis, Ente Auth, Bitwarden and others import this.
    static func linksText(_ entries: [Entry]) -> String {
        entries.map(\.account.uri).joined(separator: "\n") + "\n"
    }

    /// Google Authenticator "Transfer accounts" links, `perCode` accounts per QR code.
    static func migrationLinks(_ entries: [Entry], perCode: Int = 8) -> [String] {
        let usable = entries.filter(\.googleCompatible)
        guard !usable.isEmpty else { return [] }
        let batches = stride(from: 0, to: usable.count, by: perCode).map { Array(usable[$0..<min($0 + perCode, usable.count)]) }
        let batchID = UInt64(UInt32.random(in: 1...UInt32(Int32.max)))
        return batches.enumerated().map { index, batch in
            var payload = Data()
            for e in batch {
                let a = e.account
                var p = Data()
                p.appendField(1, bytes: a.secret)
                p.appendField(2, bytes: Data(a.name.utf8))
                p.appendField(3, bytes: Data(a.issuer.utf8))
                p.appendField(4, varint: ["SHA256": 2, "SHA512": 3][a.algorithm] ?? 1)
                p.appendField(5, varint: a.digits == 8 ? 2 : 1)
                p.appendField(6, varint: 2)   // TOTP
                payload.appendField(1, bytes: p)
            }
            payload.appendField(2, varint: 1)
            payload.appendField(3, varint: UInt64(batches.count))
            payload.appendField(4, varint: UInt64(index))
            payload.appendField(5, varint: batchID)
            let b64 = payload.base64EncodedString()
                .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            return "otpauth-migration://offline?data=\(b64)"
        }
    }
}

private extension Data {
    mutating func appendVarint(_ v: UInt64) {
        var v = v
        while v >= 0x80 { append(UInt8(v & 0x7F) | 0x80); v >>= 7 }
        append(UInt8(v))
    }
    mutating func appendField(_ number: UInt64, varint v: UInt64) {
        appendVarint(number << 3)
        appendVarint(v)
    }
    mutating func appendField(_ number: UInt64, bytes: Data) {
        appendVarint(number << 3 | 2)
        appendVarint(UInt64(bytes.count))
        append(bytes)
    }
}
