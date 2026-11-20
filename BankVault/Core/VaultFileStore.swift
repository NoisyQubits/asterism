import Foundation

/// Persists the encrypted envelope. Only ciphertext and the minimal bootstrap header ever touch disk.
struct VaultFileStore {
    let directory: URL

    var vaultURL: URL { directory.appendingPathComponent("vault.bvault") }
    var previousURL: URL { directory.appendingPathComponent("vault.previous.bvault") }

    static var standard: VaultFileStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return VaultFileStore(directory: base.appendingPathComponent("BankVault", isDirectory: true))
    }

    private var fm: FileManager { .default }

    func exists() -> Bool {
        fm.fileExists(atPath: vaultURL.path) || fm.fileExists(atPath: previousURL.path)
    }

    /// Loads the current file, falling back to the previous generation if the current one is damaged.
    func load() throws -> (envelope: VaultEnvelope, usedFallback: Bool) {
        do {
            return (try Self.decode(Data(contentsOf: vaultURL)), false)
        } catch {
            guard fm.fileExists(atPath: previousURL.path) else { throw error }
            return (try Self.decode(Data(contentsOf: previousURL)), true)
        }
    }

    func save(_ envelope: VaultEnvelope) throws {
        try prepareDirectory()
        let data = try Self.encode(envelope)
        if fm.fileExists(atPath: vaultURL.path) {
            try? fm.removeItem(at: previousURL)
            try fm.copyItem(at: vaultURL, to: previousURL)
        }
        try data.write(to: vaultURL, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)
    }

    /// Drops the previous generation (e.g. after key rotation or purging history).
    func removePrevious() {
        try? fm.removeItem(at: previousURL)
    }

    /// Keeps a copy of the current vault before it is replaced by a restore.
    @discardableResult
    func archiveCurrent(label: String) throws -> URL? {
        guard fm.fileExists(atPath: vaultURL.path) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = directory.appendingPathComponent("vault-\(label)-\(stamp).bvault")
        try fm.copyItem(at: vaultURL, to: dest)
        return dest
    }

    private func prepareDirectory() throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let marker = directory.appendingPathComponent(".metadata_never_index")
        if !fm.fileExists(atPath: marker.path) {
            fm.createFile(atPath: marker.path, contents: Data())
        }
    }

    static func encode(_ envelope: VaultEnvelope) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    static func decode(_ data: Data) throws -> VaultEnvelope {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: VaultEnvelope
        do {
            envelope = try decoder.decode(VaultEnvelope.self, from: data)
        } catch {
            throw VaultError.io("This file is not a readable Asterism file.")
        }
        guard envelope.format == VaultEnvelope.currentFormat else {
            throw VaultError.unsupportedFormat(envelope.format)
        }
        return envelope
    }
}
