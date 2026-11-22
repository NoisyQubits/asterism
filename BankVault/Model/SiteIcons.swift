import Foundation

/// A website's icon, kept inside the encrypted vault so it shows offline.
struct SiteIcon: Codable, Hashable {
    init(png: Data = Data(), fullBleed: Bool = false, custom: Bool = false, fetchedAt: Date = Date(), sourcePixels: Int = 128) {
        self.png = png; self.fullBleed = fullBleed; self.custom = custom; self.fetchedAt = fetchedAt; self.sourcePixels = sourcePixels
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        png = try c.decode(.png, default: Data())
        fullBleed = try c.decode(.fullBleed, default: false)
        custom = try c.decode(.custom, default: false)
        fetchedAt = try c.decode(.fetchedAt, default: Date())
        sourcePixels = try c.decode(.sourcePixels, default: 128)
        svg = try c.decodeIfPresent(Data.self, forKey: .svg)
    }

    /// 192×192 PNG, or empty when the site has no usable icon (so it isn't retried every time).
    var png = Data()
    /// The icon fills its square (app-style icons) rather than sitting on a light tile.
    var fullBleed = false
    /// Chosen by the owner; "Get Icons" never replaces it.
    var custom = false
    var fetchedAt = Date()
    /// Width of the original image; tiny favicons get more padding so they stay crisp.
    var sourcePixels = 128
    /// The original vector, cleaned (see `SVGIcon.sanitize`), when the icon came from an SVG.
    /// Drawn instead of `png`, so it stays sharp at any size; `png` is kept as a fallback.
    var svg: Data?

    var isVector: Bool { svg?.isEmpty == false }

    var isEmpty: Bool { png.isEmpty }

    /// Downloaded icons must come from an image at least this big, or they look blurry.
    static let minimumPixels = 256
    /// Worth showing: the owner's own image, or a downloaded one that's sharp enough.
    var isUsable: Bool { !png.isEmpty && (custom || isVector || sourcePixels >= Self.minimumPixels) }
}

extension VaultContents {
    /// The website a vault entry belongs to, for its icon: an item's link, or a bank's net-banking link.
    func iconSite(for target: VaultTarget) -> String {
        switch target {
        case .other(let id):
            guard let item = otherItems.first(where: { $0.id == id }) else { return "" }
            return BrowserSite.iconSite(of: item.url)
        case .bank(let id):
            guard let bank = bank(id) else { return "" }
            return bank.webAccess.lazy.map { BrowserSite.iconSite(of: $0.loginURL) }.first { !$0.isEmpty } ?? ""
        default:
            return ""
        }
    }

    func siteIcon(for target: VaultTarget) -> SiteIcon? {
        let site = iconSite(for: target)
        guard !site.isEmpty, let icon = siteIcons[site], icon.isUsable else { return nil }
        return icon
    }

    /// Every website in the vault, with a page to look for its icon on.
    var iconSites: [(site: String, page: String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        func add(_ url: String) {
            let site = BrowserSite.iconSite(of: url)
            guard !site.isEmpty, seen.insert(site).inserted else { return }
            out.append((site, url.contains("://") ? url : "https://" + url))
        }
        otherItems.forEach { add($0.url) }
        banks.forEach { $0.webAccess.forEach { add($0.loginURL) } }
        return out
    }
}

extension BrowserSite {
    /// Like `site(of:)`, but only for real web addresses (not IPs, local names or other schemes).
    static func iconSite(of url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        if let scheme = trimmed.range(of: "://").map({ trimmed[..<$0.lowerBound].lowercased() }),
           scheme != "http", scheme != "https" { return "" }
        let site = site(of: trimmed)
        guard site.contains(".") else { return "" }
        if site.allSatisfy({ $0.isNumber || $0 == "." }) {
            // Intranet / router addresses: they can hold your own icon, but are never downloaded.
            return isAddress(site) ? site : ""
        }
        return site
    }

    /// A plain IPv4 address such as 150.150.1.1.
    static func isAddress(_ site: String) -> Bool {
        let parts = site.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
    }
}
