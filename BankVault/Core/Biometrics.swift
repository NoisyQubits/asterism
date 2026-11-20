import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Touch ID only. There is intentionally no fallback to the Mac login password (spec §3.1).
enum Biometrics {
    static func status() -> (available: Bool, message: String) {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            return (true, "Touch ID is available.")
        }
        return (false, describe(error))
    }

    /// Returns an *evaluated* context. Passing it to the Secure Enclave key lets the key operation
    /// proceed; the key itself still enforces the biometry requirement in hardware.
    static func authenticate(reason: String) async throws -> LAContext {
        let context = LAContext()
        context.localizedFallbackTitle = ""   // hide "Use Password…"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            throw VaultError.biometryUnavailable(describe(error))
        }
        do {
            _ = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            return context
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel, .userFallback:
                throw VaultError.authenticationCancelled
            case .biometryLockout:
                throw VaultError.biometryUnavailable(lockoutMessage)
            default:
                throw VaultError.authenticationFailed(error.localizedDescription)
            }
        }
    }

    private static let lockoutMessage =
        "Touch ID is locked after too many failed attempts. Lock your Mac and sign back in with your password to re-enable it."

    static func describe(_ error: NSError?) -> String {
        guard let error, error.domain == LAError.errorDomain, let code = LAError.Code(rawValue: error.code) else {
            return error?.localizedDescription ?? "Touch ID is not available."
        }
        switch code {
        case .biometryNotAvailable:
            return "Touch ID isn't available right now. If the lid is closed, open it or connect a Touch ID keyboard."
        case .biometryNotEnrolled:
            return "No fingerprints are enrolled. Add one in System Settings → Touch ID & Password."
        case .biometryLockout:
            return lockoutMessage
        default:
            return error.localizedDescription
        }
    }
}

enum SecureEnclaveKeys {
    /// Key is bound to the *current* set of enrolled fingerprints: adding or removing a finger
    /// permanently invalidates it, and recovery is required (spec §3.1).
    static func create() throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        guard SecureEnclave.isAvailable else {
            throw VaultError.biometryUnavailable("This Mac has no Secure Enclave.")
        }
        var cfError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            [.privateKeyUsage, .biometryCurrentSet], &cfError
        ) else {
            throw VaultError.io("Could not create Secure Enclave access control.")
        }
        return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
    }

    static func agree(keyBlob: Data, context: LAContext, with publicKey: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: keyBlob, authenticationContext: context)
        return try key.sharedSecretFromKeyAgreement(with: publicKey)
    }
}
