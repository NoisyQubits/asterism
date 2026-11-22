import AppKit
import Foundation

/// Downloads a website's icon, only when the owner asks ("Get Icons"). This is the only code in
/// Asterism that uses the network. It only asks the saved website itself for its icon; when the
/// site has no sharp one, the item shows initials (the owner can add their own image instead).
/// Nothing from the vault besides the site's own address is ever sent, and no cookies.
enum SiteIconFetcher {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 25
        c.httpMaximumConnectionsPerHost = 2
        c.httpAdditionalHeaders = [
            // A plain Safari user agent, so sites serve their normal page; nothing identifies the owner.
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            "Accept-Language": "en",
        ]
        return URLSession(configuration: c)
    }()

    struct Candidate: Hashable {
        var url: URL
        var size: Int        // declared or guessed edge in pixels
        var bonus: Int       // SVGs first; then apple-touch-icon and manifest icons, made for tiles
        var isVector: Bool { bonus >= SiteIconFetcher.svgBonus - 25 }
        var score: Int { min(size, 512) + bonus }
    }

    /// Finds the best icon for a site. Returns an empty icon when none is usable.
    static func fetch(site: String, page: String) async -> SiteIcon {
        var pages: [URL] = []
        if let root = URL(string: "https://\(site)/") { pages.append(root) }
        if let www = URL(string: "https://www.\(site)/") { pages.append(www) }   // some sites only answer on www
        if let p = URL(string: page), let host = p.host(), host.lowercased() != site,
           let origin = URL(string: "https://\(host)/") { pages.append(origin) }

        var candidates: [Candidate] = []
        for page in pages {
            guard let (data, response) = await get(page, limit: 2_000_000, html: true) else { continue }
            let html = String(decoding: data, as: UTF8.self)
            let base = baseHref(in: html, base: response.url ?? page) ?? response.url ?? page
            candidates += links(in: html, base: base)
            candidates += metaImages(in: html, base: base)
            if let manifest = manifestURL(in: html, base: base) { candidates += await manifestIcons(manifest) }
            if let origin = URL(string: "/", relativeTo: base)?.absoluteURL {
                // Vector icons are sharp at any size, so the usual SVG locations are tried first.
                candidates.append(Candidate(url: origin.appendingPathComponent("favicon.svg"), size: 512, bonus: svgBonus - 20))
                candidates.append(Candidate(url: origin.appendingPathComponent("icon.svg"), size: 512, bonus: svgBonus - 25))
                candidates.append(Candidate(url: origin.appendingPathComponent("apple-touch-icon.png"), size: 180, bonus: 0))
                candidates.append(Candidate(url: origin.appendingPathComponent("apple-touch-icon-precomposed.png"), size: 180, bonus: -5))
                candidates.append(Candidate(url: origin.appendingPathComponent("favicon.ico"), size: 48, bonus: -20))
            }
            if candidates.contains(where: { $0.isVector && $0.bonus >= svgBonus }) { break }
        }
        if candidates.isEmpty, let root = pages.first {
            candidates = [Candidate(url: root.appendingPathComponent("apple-touch-icon.png"), size: 180, bonus: 0),
                          Candidate(url: root.appendingPathComponent("favicon.ico"), size: 32, bonus: -20)]
        }

        var seen = Set<URL>()
        let ordered = candidates.sorted { $0.score > $1.score }.filter { seen.insert($0.url).inserted }
        var best: (icon: SiteIcon, pixels: Int)?
        for candidate in ordered.prefix(10) {
            guard let (data, _) = await get(candidate.url, limit: 3_000_000, html: false),
                  let made = normalize(data) else { continue }
            if best == nil || made.pixels > best!.pixels { best = (made.icon, made.pixels) }
            if made.pixels >= minimumPixels { break }   // an SVG or a big enough image
        }
        // App Store artwork was tried here once; it looked out of place (ribbons, app styling),
        // so only the site's own icon is used. Below 256 px icons look blurry; initials look better.
        guard let best, best.pixels >= minimumPixels else { return SiteIcon() }
        return best.icon
    }

    /// `<base href>` changes where relative links point (icloud.com uses one).
    static func baseHref(in html: String, base: URL) -> URL? {
        let head = html.range(of: "</head>", options: .caseInsensitive).map { String(html[..<$0.upperBound]) } ?? String(html.prefix(300_000))
        guard let href = tags(named: "base", in: head).first?["href"], !href.isEmpty else { return nil }
        return URL(string: href, relativeTo: base)?.absoluteURL
    }

    // MARK: Parsing

    /// `<link rel="icon" | "apple-touch-icon" ...>` tags.
    static func links(in html: String, base: URL) -> [Candidate] {
        let head = html.range(of: "</head>", options: .caseInsensitive).map { String(html[..<$0.upperBound]) } ?? String(html.prefix(300_000))
        var out: [Candidate] = []
        for tag in tags(named: "link", in: head) {
            let rel = (tag["rel"] ?? "").lowercased()
            guard rel.contains("icon"), !rel.contains("mask-icon"), let href = tag["href"],
                  let url = resolve(href, base: base) else { continue }
            let touch = rel.contains("apple-touch-icon")
            let type = (tag["type"] ?? "").lowercased()
            var size = declaredSize(tag["sizes"]) ?? sizeInName(url.lastPathComponent) ?? (touch ? 180 : 32)
            let svg = type.contains("svg") || url.pathExtension.lowercased() == "svg"
            if svg { size = 512 }
            out.append(Candidate(url: url, size: size, bonus: svg ? svgBonus : (touch ? 40 : 0)))
        }
        return out
    }

    /// Large images some sites only declare in meta tags (Windows tiles, Google's `itemprop=image`).
    static func metaImages(in html: String, base: URL) -> [Candidate] {
        let head = html.range(of: "</head>", options: .caseInsensitive).map { String(html[..<$0.upperBound]) } ?? String(html.prefix(300_000))
        var out: [Candidate] = []
        for tag in tags(named: "meta", in: head) {
            let name = (tag["name"] ?? tag["itemprop"] ?? "").lowercased()
            guard let content = tag["content"], let url = resolve(content, base: base) else { continue }
            if name == "msapplication-tileimage" { out.append(Candidate(url: url, size: 144, bonus: 5)) }
            if name == "image", tag["itemprop"] != nil { out.append(Candidate(url: url, size: sizeInName(url.path) ?? 128, bonus: 0)) }
        }
        return out
    }

    static func manifestURL(in html: String, base: URL) -> URL? {
        for tag in tags(named: "link", in: html) where (tag["rel"] ?? "").lowercased() == "manifest" {
            if let href = tag["href"] { return resolve(href, base: base) }
        }
        return nil
    }

    static func manifestIcons(_ url: URL) async -> [Candidate] {
        guard let (data, response) = await get(url, limit: 500_000, html: true),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let icons = json["icons"] as? [[String: Any]] else { return [] }
        let base = response.url ?? url
        return icons.compactMap { icon in
            guard let src = icon["src"] as? String, let u = resolve(src, base: base) else { return nil }
            // "maskable" icons have extra padding meant to be cropped; plain ones look better on a tile.
            let maskable = (icon["purpose"] as? String ?? "").contains("maskable")
            let svg = (icon["type"] as? String ?? "").contains("svg") || u.pathExtension.lowercased() == "svg"
            if svg { return Candidate(url: u, size: 512, bonus: svgBonus - (maskable ? 10 : 0)) }
            return Candidate(url: u, size: declaredSize(icon["sizes"] as? String) ?? 192, bonus: maskable ? 0 : 30)
        }
    }

    /// Attributes of each `<name ...>` tag (simple, but enough for link tags in a page head).
    static func tags(named name: String, in html: String) -> [[String: String]] {
        guard let tagRegex = try? NSRegularExpression(pattern: "<\(name)\\b([^>]*)>", options: .caseInsensitive),
              let attrRegex = try? NSRegularExpression(pattern: #"([a-zA-Z_:-]+)\s*=\s*("([^"]*)"|'([^']*)'|([^\s"'>]+))"#) else { return [] }
        let ns = html as NSString
        return tagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { m in
            let body = ns.substring(with: m.range(at: 1))
            let bns = body as NSString
            var attrs: [String: String] = [:]
            for a in attrRegex.matches(in: body, range: NSRange(location: 0, length: bns.length)) {
                let key = bns.substring(with: a.range(at: 1)).lowercased()
                let value = [3, 4, 5].lazy.map { a.range(at: $0) }.first { $0.location != NSNotFound }.map { bns.substring(with: $0) } ?? ""
                attrs[key] = decodeEntities(value)
            }
            return attrs
        }
    }

    static func declaredSize(_ sizes: String?) -> Int? {
        guard let sizes = sizes?.lowercased(), !sizes.isEmpty else { return nil }
        if sizes.contains("any") { return 512 }
        return sizes.split(separator: " ").compactMap { $0.split(separator: "x").first.flatMap { Int($0) } }.max()
    }

    static func sizeInName(_ name: String) -> Int? {
        guard let r = name.range(of: #"(\d{2,3})x\d{2,3}"#, options: .regularExpression) else { return nil }
        return Int(name[r].split(separator: "x")[0])
    }

    static func resolve(_ href: String, base: URL) -> URL? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("data:") else { return nil }
        guard var url = URL(string: trimmed, relativeTo: base)?.absoluteURL else { return nil }
        if url.scheme == "http", var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            c.scheme = "https"
            url = c.url ?? url
        }
        return url.scheme == "https" ? url : nil
    }

    private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#x2F;", with: "/").replacingOccurrences(of: "&#47;", with: "/")
    }

    // MARK: Network

    private static func get(_ url: URL, limit: Int, html: Bool) async -> (Data, URLResponse)? {
        guard url.scheme == "https" else { return nil }
        var request = URLRequest(url: url)
        request.setValue(html ? "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.5" : "image/*,*/*;q=0.5",
                         forHTTPHeaderField: "Accept")
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            if !html, (http.mimeType ?? "").hasPrefix("text/html") { return nil }
            if response.expectedContentLength > Int64(limit) { return nil }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > limit { return nil }
            }
            return (data, response)
        } catch {
            return nil
        }
    }

    // MARK: Image

    /// Stored size: sharp at the 64-point detail icon on Retina, even zoomed in.
    static let edge = 192
    /// Smallest source accepted from a website (vector images always pass).
    static let minimumPixels = SiteIcon.minimumPixels
    /// Ranks vector icons above every bitmap.
    static let svgBonus = 100

    /// Turns any icon image (PNG, ICO, SVG, JPEG…) into a 192×192 PNG.
    /// Website icons must be roughly square: a wide logo banner would look tiny on a tile.
    static func normalize(_ input: Data, requireSquare: Bool = true) -> (icon: SiteIcon, pixels: Int)? {
        // SVGs are cleaned first (no scripts or outside links) and the vector is kept alongside the PNG.
        var svg: Data?
        var data = input
        if SVGIcon.looksLikeSVG(input) {
            if let bitmap = SVGIcon.embeddedBitmap(input) { return normalize(bitmap, requireSquare: requireSquare) }
            guard let clean = SVGIcon.sanitize(input) else { return nil }
            svg = clean; data = clean
        }
        guard let image = NSImage(data: data), !image.representations.isEmpty else { return nil }
        let biggest = image.representations.max { $0.pixelsWide < $1.pixelsWide }!
        let vector = biggest.pixelsWide <= 0          // SVG/PDF
        let pixels = vector ? 512 : min(biggest.pixelsWide, biggest.pixelsHigh)
        guard pixels >= 16 else { return nil }
        if requireSquare {
            let w = vector ? biggest.size.width : CGFloat(biggest.pixelsWide)
            let h = vector ? biggest.size.height : CGFloat(biggest.pixelsHigh)
            guard h > 0, (0.8...1.25).contains(w / h) else { return nil }
        }
        let source = NSImage(size: NSSize(width: biggest.size.width > 0 ? biggest.size.width : 1,
                                         height: biggest.size.height > 0 ? biggest.size.height : 1))
        source.addRepresentation(biggest)

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: edge, pixelsHigh: edge, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: edge, height: edge)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let w = source.size.width, h = source.size.height
        let scale = CGFloat(edge) / max(w, h)
        let drawn = NSRect(x: (CGFloat(edge) - w * scale) / 2, y: (CGFloat(edge) - h * scale) / 2, width: w * scale, height: h * scale)
        source.draw(in: drawn, from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        // Blank images (all transparent, or one flat color filling the square) are placeholders.
        var opaque = 0, samples = 0, colors = Set<UInt32>()
        for y in stride(from: 6, to: edge, by: 12) {
            for x in stride(from: 6, to: edge, by: 12) {
                guard let c = rep.colorAt(x: x, y: y) else { continue }
                samples += 1
                if c.alphaComponent > 0.1 {
                    opaque += 1
                    colors.insert(UInt32(c.redComponent * 15) << 8 | UInt32(c.greenComponent * 15) << 4 | UInt32(c.blueComponent * 15))
                }
            }
        }
        guard opaque > 8, colors.count > 1 || opaque < samples else { return nil }

        // Full-bleed when the middle of every edge is solid: the icon brings its own background.
        let mid = edge / 2, inset = 4
        // Corners are checked a little way in, so rounded squares pass but circles don't.
        let c = edge * 12 / 100
        let edgePoints = [(mid, inset), (inset, mid), (mid, edge - 1 - inset), (edge - 1 - inset, mid),
                          (c, c), (edge - 1 - c, c), (c, edge - 1 - c), (edge - 1 - c, edge - 1 - c)]
        // Small sources would look blurry stretched edge to edge, so they always sit on a tile.
        let fullBleed = edgePoints.allSatisfy { (rep.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 0) > 0.95 }
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        var icon = SiteIcon(png: png, fullBleed: fullBleed, custom: false, fetchedAt: Date(), sourcePixels: pixels)
        icon.svg = svg
        return (icon, pixels)
    }
}

/// Runs "Get Icons" for the whole vault, a few sites at a time, and reports progress.
@MainActor
final class SiteIconLoader: ObservableObject {
    static let shared = SiteIconLoader()

    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var lastResult: String?

    /// `refresh` re-downloads icons already saved (never ones the owner chose).
    func run(store: VaultStore, refresh: Bool = false, only sites: Set<String>? = nil) {
        guard !running, store.state == .unlocked else { return }
        let existing = store.contents.siteIcons
        let todo = store.contents.iconSites.filter { entry in
            if let sites, !sites.contains(entry.site) { return false }
            if BrowserSite.isAddress(entry.site) { return false }   // intranet: own images only
            guard let icon = existing[entry.site] else { return true }
            if icon.custom { return false }
            return refresh || sites != nil || !icon.isUsable   // retry sites without a sharp icon
        }
        guard !todo.isEmpty else { lastResult = "All websites already have icons."; return }
        running = true; done = 0; total = todo.count; lastResult = nil

        Task {
            var results: [String: SiteIcon] = [:]
            await withTaskGroup(of: (String, SiteIcon).self) { group in
                var queue = todo[...]
                func next() {
                    guard let entry = queue.popFirst() else { return }
                    group.addTask { (entry.site, await SiteIconFetcher.fetch(site: entry.site, page: entry.page)) }
                }
                for _ in 0..<6 { next() }
                while let (site, icon) = await group.next() {
                    results[site] = icon
                    done += 1
                    next()
                }
            }
            let found = results.values.filter { !$0.isEmpty }.count
            store.mergeSiteIcons(results, log: "Downloaded website icons (\(found) of \(results.count))")
            lastResult = found == results.count
                ? "Got icons for \(found) website\(found == 1 ? "" : "s")."
                : "Got icons for \(found) of \(results.count) websites. The rest don't offer one."
            running = false
        }
    }
}
