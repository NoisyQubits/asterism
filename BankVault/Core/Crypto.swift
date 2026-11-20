import CryptoKit
import Foundation
import Security

// MARK: - Errors

enum VaultError: LocalizedError, Equatable {
    case invalidRecoveryKeyFormat
    case recoveryKeyTypo
    case wrongRecoveryKey
    case decryptionFailed
    case unsupportedFormat(Int)
    case biometryUnavailable(String)
    case authenticationCancelled
    case authenticationFailed(String)
    case deviceKeyInvalid
    case noDeviceKey
    case vaultLocked
    case io(String)

    var errorDescription: String? {
        switch self {
        case .invalidRecoveryKeyFormat:
            return "That doesn't look like a recovery key. It should be 56 characters in groups of four."
        case .recoveryKeyTypo:
            return "The recovery key's checksum doesn't match. Check for a mistyped character."
        case .wrongRecoveryKey:
            return "This recovery key does not belong to this vault."
        case .decryptionFailed:
            return "The vault data could not be decrypted or failed its integrity check."
        case .unsupportedFormat(let v):
            return "Unsupported vault format version \(v)."
        case .biometryUnavailable(let message):
            return message
        case .authenticationCancelled:
            return "Authentication was cancelled."
        case .authenticationFailed(let message):
            return message
        case .deviceKeyInvalid:
            return "Touch ID succeeded, but this Mac's vault key could no longer be used. This happens when fingerprints are added or removed. Unlock with your recovery key to re-enroll Touch ID."
        case .noDeviceKey:
            return "Touch ID is not enrolled for this vault. Unlock with your recovery key to set it up."
        case .vaultLocked:
            return "The vault is locked."
        case .io(let message):
            return message
        }
    }
}

// MARK: - Primitives

enum VaultCrypto {
    /// AES-256-GCM. Output is nonce ‖ ciphertext ‖ tag. A fresh random nonce is used every time.
    static func seal(_ plaintext: Data, using key: SymmetricKey, aad: Data) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(), authenticating: aad)
        guard let combined = box.combined else { throw VaultError.decryptionFailed }
        return combined
    }

    static func open(_ combined: Data, using key: SymmetricKey, aad: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw VaultError.decryptionFailed
        }
    }

    static func newDataKey() -> SymmetricKey { SymmetricKey(size: .bits256) }

    static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "System CSPRNG failure")
        return Data(bytes)
    }

    static func rawBytes(of key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }

    /// Domain-separated context string bound to the vault identity; used as AAD / HKDF info.
    static func context(_ label: String, _ vaultId: UUID) -> Data {
        var data = Data("BankVault/\(label)".utf8)
        data.append(0)
        withUnsafeBytes(of: vaultId.uuid) { data.append(contentsOf: $0) }
        return data
    }
}

// MARK: - Envelope (the on-disk file)

struct DeviceKeySlot: Codable, Equatable {
    /// Opaque Secure Enclave key handle. Only usable by this Mac's Secure Enclave, and only after Touch ID.
    var keyBlob: Data
    var publicKey: Data
    var ephemeralPublicKey: Data
    var wrappedKey: Data
    var createdAt: Date
}

struct RecoveryKeySlot: Codable, Equatable {
    var salt: Data
    var wrappedKey: Data
    var createdAt: Date
}

struct VaultEnvelope: Codable, Equatable {
    static let currentFormat = 1

    var format: Int
    var vaultId: UUID
    var createdAt: Date
    var savedAt: Date
    var deviceSlot: DeviceKeySlot?
    var recoverySlot: RecoveryKeySlot
    /// AES-GCM sealed JSON of `VaultContents`. Everything except this bootstrap header is inside.
    var payload: Data
}

// MARK: - Device (Secure Enclave) slot: ECIES-style wrap

enum DeviceSlotCrypto {
    static func makeSlot(dataKey: SymmetricKey, keyBlob: Data,
                         recipient: P256.KeyAgreement.PublicKey, vaultId: UUID) throws -> DeviceKeySlot {
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
        let kek = deriveKEK(shared, ephemeral.publicKey.x963Representation, recipient.x963Representation, vaultId)
        let wrapped = try VaultCrypto.seal(VaultCrypto.rawBytes(of: dataKey), using: kek,
                                           aad: VaultCrypto.context("device-wrap/v1", vaultId))
        return DeviceKeySlot(keyBlob: keyBlob,
                             publicKey: recipient.x963Representation,
                             ephemeralPublicKey: ephemeral.publicKey.x963Representation,
                             wrappedKey: wrapped,
                             createdAt: Date())
    }

    /// `agree` performs the private-key half of ECDH. For the real vault this is the
    /// Secure Enclave key, which refuses to operate without a successful Touch ID evaluation.
    static func unwrap(_ slot: DeviceKeySlot, vaultId: UUID,
                       agree: (P256.KeyAgreement.PublicKey) throws -> SharedSecret) throws -> SymmetricKey {
        let ephemeralPub = try P256.KeyAgreement.PublicKey(x963Representation: slot.ephemeralPublicKey)
        let shared = try agree(ephemeralPub)
        let kek = deriveKEK(shared, slot.ephemeralPublicKey, slot.publicKey, vaultId)
        let raw = try VaultCrypto.open(slot.wrappedKey, using: kek, aad: VaultCrypto.context("device-wrap/v1", vaultId))
        return SymmetricKey(data: raw)
    }

    private static func deriveKEK(_ secret: SharedSecret, _ ephemeral: Data, _ recipient: Data, _ vaultId: UUID) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self,
                                       salt: ephemeral + recipient,
                                       sharedInfo: VaultCrypto.context("device-kek/v1", vaultId),
                                       outputByteCount: 32)
    }
}

// MARK: - Recovery slot

enum RecoverySlotCrypto {
    static func makeSlot(dataKey: SymmetricKey, recoveryKey: Data, vaultId: UUID) throws -> RecoveryKeySlot {
        let salt = VaultCrypto.randomBytes(32)
        let kek = deriveKEK(recoveryKey, salt, vaultId)
        let wrapped = try VaultCrypto.seal(VaultCrypto.rawBytes(of: dataKey), using: kek,
                                           aad: VaultCrypto.context("recovery-wrap/v1", vaultId))
        return RecoveryKeySlot(salt: salt, wrappedKey: wrapped, createdAt: Date())
    }

    static func unwrap(_ slot: RecoveryKeySlot, recoveryKey: Data, vaultId: UUID) throws -> SymmetricKey {
        let kek = deriveKEK(recoveryKey, slot.salt, vaultId)
        do {
            let raw = try VaultCrypto.open(slot.wrappedKey, using: kek, aad: VaultCrypto.context("recovery-wrap/v1", vaultId))
            return SymmetricKey(data: raw)
        } catch {
            throw VaultError.wrongRecoveryKey
        }
    }

    /// The recovery key is 256 bits of CSPRNG output, so HKDF (not a slow password KDF) is appropriate.
    private static func deriveKEK(_ recoveryKey: Data, _ salt: Data, _ vaultId: UUID) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: recoveryKey), salt: salt,
                               info: VaultCrypto.context("recovery-kek/v1", vaultId), outputByteCount: 32)
    }
}

// MARK: - Payload

enum PayloadCrypto {
    static func seal(_ contents: VaultContents, dataKey: SymmetricKey, vaultId: UUID) throws -> Data {
        let json = try JSONEncoder().encode(contents)
        return try VaultCrypto.seal(json, using: dataKey, aad: VaultCrypto.context("payload/v1", vaultId))
    }

    static func open(_ payload: Data, dataKey: SymmetricKey, vaultId: UUID) throws -> VaultContents {
        let json = try VaultCrypto.open(payload, using: dataKey, aad: VaultCrypto.context("payload/v1", vaultId))
        do {
            return try JSONDecoder().decode(VaultContents.self, from: json)
        } catch {
            throw VaultError.io("The vault decrypted correctly but its contents could not be read (schema mismatch).")
        }
    }
}

// MARK: - Recovery key encoding

/// 32 random bytes + 3-byte SHA-256 checksum, Crockford base32 → 56 chars, shown as 14 groups of 4.
enum RecoveryKey {
    static let keyLength = 32
    private static let checksumLength = 3
    private static let symbolCount = 56
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static func generate() -> (code: String, key: Data) {
        let key = VaultCrypto.randomBytes(keyLength)
        return (encode(key), key)
    }

    static func encode(_ key: Data) -> String {
        let payload = key + Data(SHA256.hash(data: key).prefix(checksumLength))
        let chars = base32(payload)
        return stride(from: 0, to: chars.count, by: 4)
            .map { String(chars[$0..<min($0 + 4, chars.count)]) }
            .joined(separator: "-")
    }

    static func decode(_ input: String) throws -> Data {
        var symbols: [UInt8] = []
        for ch in input.uppercased() {
            if ch == "-" || ch.isWhitespace { continue }
            let mapped: Character
            switch ch {
            case "O": mapped = "0"
            case "I", "L": mapped = "1"
            default: mapped = ch
            }
            guard let index = alphabet.firstIndex(of: mapped) else { throw VaultError.invalidRecoveryKeyFormat }
            symbols.append(UInt8(index))
        }
        guard symbols.count == symbolCount else { throw VaultError.invalidRecoveryKeyFormat }

        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for symbol in symbols {
            buffer = (buffer << 5) | UInt32(symbol)
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
            }
        }
        let key = Data(bytes.prefix(keyLength))
        let checksum = Data(bytes.dropFirst(keyLength).prefix(checksumLength))
        guard Data(SHA256.hash(data: key).prefix(checksumLength)) == checksum else { throw VaultError.recoveryKeyTypo }
        return key
    }

    private static func base32(_ data: Data) -> [Character] {
        var out: [Character] = []
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[Int((buffer >> UInt32(bits)) & 0x1F)])
            }
        }
        if bits > 0 { out.append(alphabet[Int((buffer << UInt32(5 - bits)) & 0x1F)]) }
        return out
    }
}
