import CryptoKit
import XCTest
@testable import BankVault

final class CryptoTests: XCTestCase {
    let vaultId = UUID()

    func testRecoveryKeyRoundTrip() throws {
        let (code, key) = RecoveryKey.generate()
        XCTAssertEqual(code.split(separator: "-").count, 14)
        XCTAssertEqual(try RecoveryKey.decode(code), key)
        // Lowercase, spaces instead of dashes, ambiguous letters are tolerated.
        let sloppy = code.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "0", with: "o")
        XCTAssertEqual(try RecoveryKey.decode(sloppy), key)
    }

    func testRecoveryKeyDetectsTypo() throws {
        let (code, _) = RecoveryKey.generate()
        var chars = Array(code)
        chars[5] = chars[5] == "A" ? "B" : "A"
        XCTAssertThrowsError(try RecoveryKey.decode(String(chars))) { error in
            XCTAssertEqual(error as? VaultError, .recoveryKeyTypo)
        }
        XCTAssertThrowsError(try RecoveryKey.decode("ABCD-EFGH")) { error in
            XCTAssertEqual(error as? VaultError, .invalidRecoveryKeyFormat)
        }
    }

    func testRecoverySlotWrapUnwrap() throws {
        let dek = VaultCrypto.newDataKey()
        let (_, raw) = RecoveryKey.generate()
        let slot = try RecoverySlotCrypto.makeSlot(dataKey: dek, recoveryKey: raw, vaultId: vaultId)
        let out = try RecoverySlotCrypto.unwrap(slot, recoveryKey: raw, vaultId: vaultId)
        XCTAssertEqual(VaultCrypto.rawBytes(of: out), VaultCrypto.rawBytes(of: dek))

        let (_, other) = RecoveryKey.generate()
        XCTAssertThrowsError(try RecoverySlotCrypto.unwrap(slot, recoveryKey: other, vaultId: vaultId))
        // Slot is bound to the vault identity.
        XCTAssertThrowsError(try RecoverySlotCrypto.unwrap(slot, recoveryKey: raw, vaultId: UUID()))
    }

    /// Uses a software P-256 key in place of the Secure Enclave key; the construction is identical.
    func testDeviceSlotWrapUnwrap() throws {
        let dek = VaultCrypto.newDataKey()
        let deviceKey = P256.KeyAgreement.PrivateKey()
        let slot = try DeviceSlotCrypto.makeSlot(dataKey: dek, keyBlob: Data(), recipient: deviceKey.publicKey, vaultId: vaultId)
        let out = try DeviceSlotCrypto.unwrap(slot, vaultId: vaultId) { try deviceKey.sharedSecretFromKeyAgreement(with: $0) }
        XCTAssertEqual(VaultCrypto.rawBytes(of: out), VaultCrypto.rawBytes(of: dek))

        let wrongKey = P256.KeyAgreement.PrivateKey()
        XCTAssertThrowsError(try DeviceSlotCrypto.unwrap(slot, vaultId: vaultId) { try wrongKey.sharedSecretFromKeyAgreement(with: $0) })
    }

    func testPayloadIsAuthenticatedAndBound() throws {
        let dek = VaultCrypto.newDataKey()
        var contents = VaultContents()
        contents.banks.append(Bank(name: "Test Bank"))
        let sealed = try PayloadCrypto.seal(contents, dataKey: dek, vaultId: vaultId)
        XCTAssertEqual(try PayloadCrypto.open(sealed, dataKey: dek, vaultId: vaultId), contents)

        // Plaintext must not appear in ciphertext.
        XCTAssertNil(sealed.range(of: Data("Test Bank".utf8)))

        var tampered = sealed
        tampered[tampered.count / 2] ^= 0x01
        XCTAssertThrowsError(try PayloadCrypto.open(tampered, dataKey: dek, vaultId: vaultId))
        XCTAssertThrowsError(try PayloadCrypto.open(sealed, dataKey: dek, vaultId: UUID()))
        XCTAssertThrowsError(try PayloadCrypto.open(sealed, dataKey: VaultCrypto.newDataKey(), vaultId: vaultId))
    }

    func testNoncesAreUnique() throws {
        let dek = VaultCrypto.newDataKey()
        let a = try VaultCrypto.seal(Data("x".utf8), using: dek, aad: Data())
        let b = try VaultCrypto.seal(Data("x".utf8), using: dek, aad: Data())
        XCTAssertNotEqual(a.prefix(12), b.prefix(12))
    }

    func testFileStoreSaveLoadAndFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = VaultFileStore(directory: dir)
        let dek = VaultCrypto.newDataKey()
        let (_, raw) = RecoveryKey.generate()
        var env = VaultEnvelope(format: 1, vaultId: vaultId, createdAt: Date(), savedAt: Date(), deviceSlot: nil,
                                recoverySlot: try RecoverySlotCrypto.makeSlot(dataKey: dek, recoveryKey: raw, vaultId: vaultId),
                                payload: try PayloadCrypto.seal(VaultContents(), dataKey: dek, vaultId: vaultId))
        try store.save(env)
        env.payload = try PayloadCrypto.seal(VaultContents(banks: [Bank(name: "B")]), dataKey: dek, vaultId: vaultId)
        try store.save(env)

        let loaded = try store.load()
        XCTAssertFalse(loaded.usedFallback)
        XCTAssertEqual(loaded.envelope.payload, env.payload)

        let attrs = try FileManager.default.attributesOfItem(atPath: store.vaultURL.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // Corrupt the main file: the previous generation is used.
        try Data("garbage".utf8).write(to: store.vaultURL)
        let fallback = try store.load()
        XCTAssertTrue(fallback.usedFallback)
    }
}

final class ModelTests: XCTestCase {
    func testHistoryIsOptIn() {
        let old = SecretValue("old")
        var new = SecretValue("new")
        new.carryHistory(from: old)
        XCTAssertTrue(new.history.isEmpty)

        new.keepHistory = true
        new.carryHistory(from: old)
        XCTAssertEqual(new.history.map(\.value), ["old"])

        var same = SecretValue("old", keepHistory: true)
        same.carryHistory(from: old)
        XCTAssertTrue(same.history.isEmpty)
    }

    func testBankHistoryAcrossNestedProfiles() {
        var bank = Bank(name: "X")
        bank.webAccess = [WebAccess(password: SecretValue("p1", keepHistory: true))]
        let original = bank
        bank.webAccess[0].password.value = "p2"
        bank.carryHistory(from: original)
        XCTAssertEqual(bank.webAccess[0].password.history.first?.value, "p1")
    }

    func testPurgeHistory() {
        var c = VaultContents()
        var card = Card()
        card.pin = SecretValue("1", keepHistory: true)
        card.pin.history = [SecretHistoryEntry(value: "0")]
        c.cards = [card]
        XCTAssertEqual(c.historyEntryCount, 1)
        c.purgeAllHistory()
        XCTAssertEqual(c.historyEntryCount, 0)
    }

    func testSearchNeverMatchesSecrets() {
        var c = VaultContents()
        var bank = Bank(name: "Alpha Bank", tags: ["salary"])
        bank.accounts = [BankAccount(accountNumber: "000123456789")]
        bank.webAccess = [WebAccess(userId: "alphauser", password: SecretValue("supersecret"))]
        bank.securityQuestions = [SecurityQuestion(question: "Pet?", answer: SecretValue("fluffy"))]
        c.banks = [bank]
        var card = Card(kind: .credit, nickname: "Travel")
        card.number = SecretValue("4111111111111111")
        card.pin = SecretValue("9876")
        c.cards = [card]

        XCTAssertEqual(VaultSearch.search("alpha", in: c).count, 1)
        XCTAssertEqual(VaultSearch.search("salary", in: c).count, 1)
        XCTAssertEqual(VaultSearch.search("alphauser", in: c).count, 1)
        XCTAssertEqual(VaultSearch.search("6789", in: c).count, 1)
        XCTAssertEqual(VaultSearch.search("1111", in: c).count, 1)  // card last four
        XCTAssertTrue(VaultSearch.search("supersecret", in: c).isEmpty)
        XCTAssertTrue(VaultSearch.search("fluffy", in: c).isEmpty)
        XCTAssertTrue(VaultSearch.search("9876", in: c).isEmpty)
        XCTAssertTrue(VaultSearch.search("41111111", in: c).isEmpty)
    }

    func testRecoveryKeyNotStoredInEnvelope() throws {
        let (code, raw) = RecoveryKey.generate()
        let id = UUID()
        let dek = VaultCrypto.newDataKey()
        let env = VaultEnvelope(format: 1, vaultId: id, createdAt: Date(), savedAt: Date(), deviceSlot: nil,
                                recoverySlot: try RecoverySlotCrypto.makeSlot(dataKey: dek, recoveryKey: raw, vaultId: id),
                                payload: try PayloadCrypto.seal(VaultContents(), dataKey: dek, vaultId: id))
        let json = try VaultFileStore.encode(env)
        XCTAssertNil(json.range(of: Data(code.utf8)))
        XCTAssertNil(json.range(of: raw))
        XCTAssertNil(json.range(of: Data(raw.base64EncodedString().utf8)))
        XCTAssertNil(json.range(of: Data(VaultCrypto.rawBytes(of: dek).base64EncodedString().utf8)))
    }
}
