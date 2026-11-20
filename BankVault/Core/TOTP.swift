import CryptoKit
import Foundation

/// RFC 6238 time-based one-time passwords, computed locally from an otpauth:// URI or base32 secret.
struct TOTP {
    enum Algorithm { case sha1, sha256, sha512 }

    let secret: Data
    var digits = 6
    var period = 30
    var algorithm: Algorithm = .sha1

    init?(_ input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("otpauth://") {
            guard let components = URLComponents(string: trimmed),
                  let items = components.queryItems,
                  let secretText = items.first(where: { $0.name.lowercased() == "secret" })?.value,
                  let secret = Self.base32Decode(secretText) else { return nil }
            self.secret = secret
            for item in items {
                guard let value = item.value else { continue }
                switch item.name.lowercased() {
                case "digits": digits = Int(value).map { min(max($0, 6), 8) } ?? 6
                case "period": period = Int(value).map { max($0, 1) } ?? 30
                case "algorithm":
                    switch value.uppercased() {
                    case "SHA256": algorithm = .sha256
                    case "SHA512": algorithm = .sha512
                    default: algorithm = .sha1
                    }
                default: break
                }
            }
        } else {
            guard let secret = Self.base32Decode(trimmed) else { return nil }
            self.secret = secret
        }
        guard !secret.isEmpty else { return nil }
    }

    func code(at date: Date = Date()) -> String {
        var counter = UInt64(date.timeIntervalSince1970 / Double(period)).bigEndian
        let message = withUnsafeBytes(of: &counter) { Data($0) }
        let key = SymmetricKey(data: secret)
        let mac: [UInt8]
        switch algorithm {
        case .sha1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let binary = (UInt32(mac[offset] & 0x7F) << 24) | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
        var modulus: UInt32 = 1
        for _ in 0..<digits { modulus *= 10 }
        let value = binary % modulus
        return String(format: "%0\(digits)u", value)
    }

    func secondsRemaining(at date: Date = Date()) -> Int {
        period - Int(date.timeIntervalSince1970) % period
    }

    /// RFC 4648 base32 (A–Z, 2–7), case-insensitive, ignoring spaces, dashes and padding.
    static func base32Decode(_ text: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for ch in text.uppercased() where !(ch == "=" || ch == " " || ch == "-") {
            guard let index = alphabet.firstIndex(of: ch) else { return nil }
            buffer = (buffer << 5) | UInt32(index)
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
            }
        }
        return bytes.isEmpty ? nil : Data(bytes)
    }
}
