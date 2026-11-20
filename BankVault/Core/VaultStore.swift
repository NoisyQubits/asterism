import CryptoKit
import Foundation
import SwiftUI

/// A freshly generated key set that has not been written to disk yet. It's committed only
/// after the user confirms they have stored the recovery key.
struct PendingKeys {
    let envelope: VaultEnvelope
    let dataKey: SymmetricKey
    let contents: VaultContents
    let recoveryCode: String
}

@MainActor
final class VaultStore: ObservableObject {
    enum State: Equatable { case needsSetup, locked, unlocked }

    @Published private(set) var state: State
    /// Decrypted vault. Empty whenever the vault is locked.
    @Published private(set) var contents = VaultContents()
    @Published var errorMessage: String?
    @Published private(set) var loadWarning: String?
    @Published private(set) var busy = false

    private(set) var envelope: VaultEnvelope?
    private var dataKey: SymmetricKey?
    private var stepUpValidUntil: Date?
    /// Auto-prompt Touch ID once at launch, but not after an explicit lock.
    var shouldAutoPrompt = true

    let files: VaultFileStore
    private lazy var autoLock = AutoLockMonitor { [weak self] reason in self?.lock(reason: reason) }

    init(files: VaultFileStore = .standard) {
        self.files = files
        if files.exists() {
            state = .locked
            do {
                let loaded = try files.load()
                envelope = loaded.envelope
                if loaded.usedFallback {
                    loadWarning = "The main vault file was damaged. The previous saved copy was loaded instead."
                }
            } catch {
                loadWarning = "The vault file could not be read: \(error.localizedDescription) You can restore from a backup."
            }
        } else {
            state = .needsSetup
        }
    }

    var hasDeviceKey: Bool { envelope?.deviceSlot != nil }
    private(set) var isDemo = false

    #if DEBUG
    func startDemo(with demoContents: VaultContents) {
        let id = UUID()
        let key = VaultCrypto.newDataKey()
        let (_, raw) = RecoveryKey.generate()
        envelope = VaultEnvelope(format: VaultEnvelope.currentFormat, vaultId: id, createdAt: Date(), savedAt: Date(),
                                 deviceSlot: nil,
                                 recoverySlot: try! RecoverySlotCrypto.makeSlot(dataKey: key, recoveryKey: raw, vaultId: id),
                                 payload: Data())
        isDemo = true
        dataKey = key
        contents = demoContents
        enterUnlocked()
    }
    #endif
    var recoveryKeyCreatedAt: Date? { envelope?.recoverySlot.createdAt }
    var deviceKeyCreatedAt: Date? { envelope?.deviceSlot?.createdAt }

    // MARK: Setup

    /// Generates keys, enrolls the Secure Enclave key and proves Touch ID can unwrap it. Nothing is saved yet.
    func prepareNewVault() async throws -> PendingKeys {
        var contents = VaultContents()
        contents.log("Vault created")
        return try await generateKeys(vaultId: UUID(), createdAt: Date(), contents: contents,
                                      reason: "confirm Touch ID for your new vault")
    }

    func commit(_ pending: PendingKeys, logMessage: String? = nil) throws {
        var contents = pending.contents
        if let logMessage { contents.log(logMessage) }
        var envelope = pending.envelope
        envelope.payload = try PayloadCrypto.seal(contents, dataKey: pending.dataKey, vaultId: envelope.vaultId)
        try files.save(envelope)
        files.removePrevious()   // old generation was under the old keys
        self.envelope = envelope
        self.dataKey = pending.dataKey
        self.contents = contents
        enterUnlocked()
    }

    private func generateKeys(vaultId: UUID, createdAt: Date, contents: VaultContents, reason: String) async throws -> PendingKeys {
        let dataKey = VaultCrypto.newDataKey()
        let deviceSlot = try await enrollDeviceKey(dataKey: dataKey, vaultId: vaultId, reason: reason)
        let (code, rawRecovery) = RecoveryKey.generate()
        let recoverySlot = try RecoverySlotCrypto.makeSlot(dataKey: dataKey, recoveryKey: rawRecovery, vaultId: vaultId)
        let envelope = VaultEnvelope(format: VaultEnvelope.currentFormat, vaultId: vaultId, createdAt: createdAt,
                                     savedAt: Date(), deviceSlot: deviceSlot, recoverySlot: recoverySlot,
                                     payload: Data())
        return PendingKeys(envelope: envelope, dataKey: dataKey, contents: contents, recoveryCode: code)
    }

    /// Creates a new Secure Enclave key, wraps the data key to it, then performs a real Touch ID unwrap to verify.
    private func enrollDeviceKey(dataKey: SymmetricKey, vaultId: UUID, reason: String) async throws -> DeviceKeySlot {
        let status = Biometrics.status()
        guard status.available else { throw VaultError.biometryUnavailable(status.message) }
        let seKey = try SecureEnclaveKeys.create()
        let slot = try DeviceSlotCrypto.makeSlot(dataKey: dataKey, keyBlob: seKey.dataRepresentation,
                                                 recipient: seKey.publicKey, vaultId: vaultId)
        let context = try await Biometrics.authenticate(reason: reason)
        let check = try DeviceSlotCrypto.unwrap(slot, vaultId: vaultId) { pub in
            try SecureEnclaveKeys.agree(keyBlob: slot.keyBlob, context: context, with: pub)
        }
        guard VaultCrypto.rawBytes(of: check) == VaultCrypto.rawBytes(of: dataKey) else {
            throw VaultError.deviceKeyInvalid
        }
        context.invalidate()
        return slot
    }

    // MARK: Unlock / lock

    func unlockWithTouchID() async {
        guard state == .locked, !busy else { return }
        guard let envelope else { errorMessage = loadWarning ?? VaultError.io("No vault file.").localizedDescription; return }
        guard let slot = envelope.deviceSlot else { errorMessage = VaultError.noDeviceKey.localizedDescription; return }
        busy = true
        defer { busy = false }
        do {
            let context = try await Biometrics.authenticate(reason: "unlock your vault")
            defer { context.invalidate() }
            let key: SymmetricKey
            do {
                key = try DeviceSlotCrypto.unwrap(slot, vaultId: envelope.vaultId) { pub in
                    try SecureEnclaveKeys.agree(keyBlob: slot.keyBlob, context: context, with: pub)
                }
            } catch {
                throw VaultError.deviceKeyInvalid
            }
            try open(envelope: envelope, dataKey: key)
        } catch VaultError.authenticationCancelled {
            // Silent: the user chose to cancel.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Recovery unlock (spec §3.4): explicitly initiated, logged, followed by Touch ID re-enrollment.
    /// Returns a warning if re-enrollment couldn't be completed.
    func unlockWithRecoveryKey(_ code: String) async throws -> String? {
        guard let envelope else { throw VaultError.io(loadWarning ?? "No vault file.") }
        let raw = try RecoveryKey.decode(code)
        let key = try RecoverySlotCrypto.unwrap(envelope.recoverySlot, recoveryKey: raw, vaultId: envelope.vaultId)
        try open(envelope: envelope, dataKey: key)
        update(log: "Unlocked with recovery key") { _ in }
        do {
            try await reenrollTouchID()
            return nil
        } catch {
            return "Vault unlocked, but Touch ID could not be re-enrolled: \(error.localizedDescription) You can retry from Settings."
        }
    }

    private func open(envelope: VaultEnvelope, dataKey: SymmetricKey) throws {
        let contents = try PayloadCrypto.open(envelope.payload, dataKey: dataKey, vaultId: envelope.vaultId)
        self.envelope = envelope
        self.dataKey = dataKey
        self.contents = contents
        enterUnlocked()
    }

    private func enterUnlocked() {
        VaultStore.current = self
        errorMessage = nil
        stepUpValidUntil = nil
        state = .unlocked
        // Deferred to the next run-loop turn: never touch NSApp/NSEvent before the app has finished launching.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.state == .unlocked else { return }
            self.autoLock.start()
        }
    }

    func lock(reason: String = "manual") {
        guard state == .unlocked else { return }
        flushUsage()
        autoLock.stop()
        ClipboardGuard.shared.clearIfOwned()
        DocImageCache.shared.removeAll()
        dataKey = nil
        contents = VaultContents()
        stepUpValidUntil = nil
        shouldAutoPrompt = false
        state = .locked
    }

    // MARK: Step-up authentication for reveals

    /// Re-authenticates before revealing/copying sensitive values. A successful check is honoured for 30 s.
    /// Note: the vault is already decrypted in memory while unlocked; this is a UI gate, not a crypto boundary.
    func authorizeReveal(risk: SecretRisk, reason: String) async -> Bool {
        guard state == .unlocked else { return false }
        let required = VaultSettings.stepUpAll || (risk == .high && VaultSettings.stepUpHighRisk)
        guard required else { return true }
        if let until = stepUpValidUntil, until > Date() { return true }
        do {
            let context = try await Biometrics.authenticate(reason: reason)
            context.invalidate()
            stepUpValidUntil = Date().addingTimeInterval(30)
            return true
        } catch VaultError.authenticationCancelled {
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: Mutation

    @discardableResult
    func update(log message: String? = nil, _ body: (inout VaultContents) -> Void) -> Bool {
        guard state == .unlocked else { return false }
        var next = contents
        body(&next)
        if let message { next.log(message) }
        do {
            try persist(next)
            contents = next
            return true
        } catch {
            errorMessage = "Couldn't save the vault: \(error.localizedDescription)"
            return false
        }
    }

    private func persist(_ next: VaultContents) throws {
        guard var envelope, let dataKey else { throw VaultError.vaultLocked }
        envelope.payload = try PayloadCrypto.seal(next, dataKey: dataKey, vaultId: envelope.vaultId)
        envelope.savedAt = Date()
        try files.save(envelope)
        self.envelope = envelope
    }

    func upsertBank(_ bank: Bank) {
        update(log: "Saved bank “\(bank.name)”") { c in
            if let i = c.banks.firstIndex(where: { $0.id == bank.id }) { c.banks[i] = bank } else { c.banks.append(bank) }
        }
    }

    func deleteBank(_ id: UUID) {
        let name = contents.bank(id)?.name ?? "bank"
        update(log: "Deleted bank “\(name)”") { c in
            c.banks.removeAll { $0.id == id }
            for i in c.cards.indices where c.cards[i].bankId == id { c.cards[i].bankId = nil }
        }
    }

    func upsertCard(_ card: Card) {
        update(log: "Saved card “\(card.displayName)”") { c in
            if let i = c.cards.firstIndex(where: { $0.id == card.id }) { c.cards[i] = card } else { c.cards.append(card) }
        }
    }

    func deleteCard(_ id: UUID) {
        let name = contents.cards.first { $0.id == id }?.displayName ?? "card"
        update(log: "Deleted card “\(name)”") { c in c.cards.removeAll { $0.id == id } }
    }

    func upsertOtherItem(_ item: OtherItem) {
        update(log: "Saved item “\(item.title)”") { c in
            if let i = c.otherItems.firstIndex(where: { $0.id == item.id }) { c.otherItems[i] = item } else { c.otherItems.append(item) }
        }
    }

    func deleteOtherItem(_ id: UUID) {
        let name = contents.otherItems.first { $0.id == id }?.title ?? "item"
        update(log: "Deleted item “\(name)”") { c in c.otherItems.removeAll { $0.id == id } }
    }

    // MARK: Usage tracking

    /// The store the app is using, so copy buttons anywhere can record a copy.
    static weak var current: VaultStore?
    private var usageSave: Task<Void, Never>?
    private var usageDirty = false

    /// Notes that a field was copied. Saved a few seconds later, so quick bursts of copies cost one write.
    func recordUse(_ target: VaultTarget, field: String, kind: UsageKind) {
        guard state == .unlocked, UserDefaults.standard.object(forKey: SettingsKey.trackUsage) as? Bool ?? true else { return }
        contents.recordUse(target, field: field, kind: kind)
        usageDirty = true
        usageSave?.cancel()
        usageSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.flushUsage()
        }
    }

    private func flushUsage() {
        usageSave?.cancel()
        guard usageDirty, state == .unlocked else { return }
        usageDirty = false
        try? persist(contents)
    }

    func clearUsage() {
        usageDirty = false
        update(log: "Cleared usage history") { c in c.usage.removeAll() }
    }

    func updateProfile(_ profile: Profile) {
        update(log: "Updated profile") { c in c.profile = profile }
    }

    /// Saves the generator's lists and options. Not logged: it changes with every tweak.
    func updateGenerator(_ recipe: PasswordRecipe) {
        guard recipe != contents.generator else { return }
        update { c in c.generator = recipe }
    }

    func upsertDocument(_ doc: IDDocument) {
        update(log: "Saved document “\(doc.displayName)”") { c in
            if let i = c.documents.firstIndex(where: { $0.id == doc.id }) { c.documents[i] = doc } else { c.documents.append(doc) }
        }
    }

    func deleteDocument(_ id: UUID) {
        let name = contents.documents.first { $0.id == id }?.displayName ?? "document"
        update(log: "Deleted document “\(name)”") { c in c.documents.removeAll { $0.id == id } }
    }

    @discardableResult
    /// Imports merged logins; returns (added, updated), or nil if saving failed.
    func importLogins(_ logins: [MergedLogin], category: String, sources: String) -> (added: Int, updated: Int)? {
        var preview = contents
        let counts = preview.applyImport(logins, category: category)
        let ok = update(log: "Imported \(counts.added) logins and updated \(counts.updated) from \(sources)") { c in
            _ = c.applyImport(logins, category: category)
        }
        return ok ? counts : nil
    }

    func importItems(_ items: [OtherItem], source: String) -> Bool {
        update(log: "Imported \(items.count) logins from \(source)") { c in c.otherItems.append(contentsOf: items) }
    }

    /// Adds 2FA codes: some onto existing items, the rest as new items.
    func importAuthenticators(attach: [(UUID, String)], newItems: [OtherItem]) -> Bool {
        update(log: "Imported \(attach.count + newItems.count) authenticator codes") { c in
            for (id, uri) in attach {
                guard let i = c.otherItems.firstIndex(where: { $0.id == id }) else { continue }
                c.otherItems[i].totp.value = uri
                c.otherItems[i].updatedAt = Date()
            }
            c.otherItems.append(contentsOf: newItems)
        }
    }

    func changePassword(_ entry: PasswordEntry, to new: String) -> Bool {
        update(log: "Changed password for “\(entry.title)”") { c in c.changePassword(entry.source, to: new) }
    }

    func setTwoFactorNote(_ method: TwoFactorMethod?, for itemID: UUID) {
        update { c in c.twoFactorNotes[itemID.uuidString] = method }
    }

    func setBackupCodes(_ codes: [BackupCode], for itemID: UUID) {
        guard let title = contents.otherItems.first(where: { $0.id == itemID })?.title else { return }
        update(log: "Saved backup codes for \(title)") { c in
            if let i = c.otherItems.firstIndex(where: { $0.id == itemID }) {
                c.otherItems[i].backupCodes = codes
                c.otherItems[i].updatedAt = Date()
            }
        }
    }

    /// Saves downloaded icons; never replaces one the owner chose.
    func mergeSiteIcons(_ icons: [String: SiteIcon], log message: String? = nil) {
        update(log: message) { c in
            for (site, icon) in icons where c.siteIcons[site]?.custom != true { c.siteIcons[site] = icon }
        }
    }

    /// Sets (or with nil, forgets) one website's icon.
    func setSiteIcon(_ icon: SiteIcon?, for site: String) {
        guard !site.isEmpty else { return }
        update { c in c.siteIcons[site] = icon }
    }

    func removeAllSiteIcons() {
        update(log: "Removed website icons") { c in c.siteIcons.removeAll() }
    }

    func updateQuickPins(_ change: (inout QuickPins) -> Void) {
        update { c in change(&c.quickPins) }
    }

    func setHealthIgnored(_ id: String, _ ignored: Bool) {
        update { c in
            if ignored { c.healthIgnored.insert(id) } else { c.healthIgnored.remove(id) }
        }
    }

    func purgeAllHistory() {
        if update(log: "Deleted all secret history", { $0.purgeAllHistory() }) {
            files.removePrevious()
        }
    }

    // MARK: Key management

    func reenrollTouchID() async throws {
        guard var envelope, let dataKey else { throw VaultError.vaultLocked }
        let slot = try await enrollDeviceKey(dataKey: dataKey, vaultId: envelope.vaultId,
                                             reason: "enroll Touch ID for your vault")
        envelope.deviceSlot = slot
        self.envelope = envelope
        update(log: "Touch ID re-enrolled") { _ in }
    }

    /// New data key, new Secure Enclave key, new recovery key. Old recovery key stops working for this vault
    /// (but still opens any older backups).
    func prepareKeyRotation() async throws -> PendingKeys {
        guard let envelope, state == .unlocked else { throw VaultError.vaultLocked }
        return try await generateKeys(vaultId: envelope.vaultId, createdAt: envelope.createdAt, contents: contents,
                                      reason: "confirm Touch ID for your new vault keys")
    }

    // MARK: Backup / restore

    func exportBackup(to url: URL) throws {
        guard let envelope, state == .unlocked else { throw VaultError.vaultLocked }
        try VaultFileStore.encode(envelope).write(to: url, options: [.atomic])
        UserDefaults.standard.set(Date(), forKey: SettingsKey.lastBackupAt)
        update(log: "Encrypted backup created") { _ in }
    }

    /// Validates the backup fully (recovery key + authenticated decryption) before replacing anything.
    func restoreBackup(from url: URL, recoveryCode: String) async throws -> String? {
        let backup = try VaultFileStore.decode(Data(contentsOf: url))
        let raw = try RecoveryKey.decode(recoveryCode)
        let key = try RecoverySlotCrypto.unwrap(backup.recoverySlot, recoveryKey: raw, vaultId: backup.vaultId)
        var restored = try PayloadCrypto.open(backup.payload, dataKey: key, vaultId: backup.vaultId)
        restored.log("Restored from encrypted backup")

        try files.archiveCurrent(label: "before-restore")
        var envelope = backup
        envelope.deviceSlot = nil   // the backup's device key may belong to another Mac
        envelope.payload = try PayloadCrypto.seal(restored, dataKey: key, vaultId: backup.vaultId)
        try files.save(envelope)
        files.removePrevious()
        loadWarning = nil
        if state == .unlocked { autoLock.stop() }
        try open(envelope: envelope, dataKey: key)
        do {
            try await reenrollTouchID()
            return nil
        } catch {
            return "Backup restored, but Touch ID could not be enrolled: \(error.localizedDescription) You can retry from Settings."
        }
    }

    // MARK: Integrity

    func verifyIntegrity() -> [String] {
        guard let dataKey, state == .unlocked else { return ["The vault is locked."] }
        var report: [String] = []
        do {
            let onDisk = try VaultFileStore.decode(Data(contentsOf: files.vaultURL))
            let decoded = try PayloadCrypto.open(onDisk.payload, dataKey: dataKey, vaultId: onDisk.vaultId)
            report.append("✓ Vault file decrypts and passes its authentication check.")
            report.append(decoded == contents ? "✓ File on disk matches what's open." : "⚠︎ File on disk differs from what's open.")
            if let rs = onDisk.deviceSlot { report.append("✓ Touch ID key slot present (enrolled \(rs.createdAt.formatted(date: .abbreviated, time: .omitted))).") }
            else { report.append("⚠︎ No Touch ID key slot. Re-enroll from Settings.") }
            report.append("✓ Recovery key slot present.")
        } catch {
            report.append("✗ \(error.localizedDescription)")
        }
        let bankIds = Set(contents.banks.map(\.id))
        let dangling = contents.cards.filter { $0.bankId != nil && !bankIds.contains($0.bankId!) }
        report.append(dangling.isEmpty ? "✓ All card ↔ bank links are valid." : "⚠︎ \(dangling.count) card(s) link to a missing bank.")
        return report
    }
}
