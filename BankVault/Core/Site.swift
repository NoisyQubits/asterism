import Foundation

/// Which website a saved link belongs to, for icons and matching.
enum BrowserSite {
    private static let secondLevel: Set<String> = ["co", "com", "net", "org", "gov", "ac", "edu", "nic", "res", "gen", "firm", "ind", "ltd", "plc", "ne", "or", "bank", "fin"]  // "bank.in": Indian banks' new domains (hdfc.bank.in)

    /// The registrable part of a URL's host: "https://accounts.google.co.in/x" → "google.co.in".
    static func site(of url: String) -> String {
        let raw = url.contains("://") ? url : "https://" + url
        guard let host = URL(string: raw)?.host()?.lowercased(), !host.isEmpty else { return "" }
        if host.allSatisfy({ $0.isNumber || $0 == "." }) || !host.contains(".") { return host }
        let labels = host.split(separator: ".").map(String.init)
        if labels.count >= 3, labels.last!.count == 2, secondLevel.contains(labels[labels.count - 2]) {
            return labels.suffix(3).joined(separator: ".")
        }
        return labels.suffix(2).joined(separator: ".")
    }
}
