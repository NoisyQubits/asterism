import Foundation

/// A one-time recovery code for an account's two-step verification (Google, Discord, GitHub…).
struct BackupCode: Identifiable, Codable, Hashable {
    var id = UUID()
    var code: String
    var used = false
    var usedAt: Date?
}

enum BackupCodeParser {
    /// Pulls the codes out of whatever the site gave you: pasted text or its downloaded .txt file.
    ///
    /// Handles one code per line, several per line (Google prints two columns), bullets and numbering
    /// ("1.", "*", "-"), and ignores headings, dates and email addresses around them.
    static func parse(_ text: String) -> [String] {
        var codes: [String] = []
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            // Strip list markers: "1.", "1)", "*", "-", "•", "□".
            if let r = line.range(of: #"^(\d{1,2}[.)]|[*•\-□☐])\s+"#, options: .regularExpression) {
                line.removeSubrange(r)
            }
            // Columns are separated by tabs, commas, semicolons or 2+ spaces; "1234 5678" stays one code.
            let tokens = line.replacingOccurrences(of: #"\t|,|;|\s{2,}"#, with: "\n", options: .regularExpression)
                .components(separatedBy: "\n")
            for token in tokens {
                var t = token.trimmingCharacters(in: .whitespaces)
                // Second columns carry their own numbering ("6. 2345 6789").
                if let r = t.range(of: #"^(\d{1,2}[.)]|[*•\-□☐])\s+"#, options: .regularExpression) { t.removeSubrange(r) }
                if isCode(t), !codes.contains(t) { codes.append(t) }
            }
        }
        return codes
    }

    static func isCode(_ token: String) -> Bool {
        guard !token.isEmpty, token.filter({ $0 == " " }).count <= 1 else { return false }
        let core = token.filter { $0 != " " && $0 != "-" }
        guard (6...32).contains(core.count), core.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        return core.contains(where: \.isNumber)
    }
}

extension OtherItem {
    var unusedBackupCodes: [BackupCode] { backupCodes.filter { !$0.used } }

    /// Marks the first unused code as used and returns it.
    mutating func takeNextBackupCode() -> String? {
        guard let i = backupCodes.firstIndex(where: { !$0.used }) else { return nil }
        backupCodes[i].used = true
        backupCodes[i].usedAt = Date()
        return backupCodes[i].code
    }
}
