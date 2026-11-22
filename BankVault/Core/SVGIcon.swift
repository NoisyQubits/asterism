import Foundation

/// Makes an SVG safe and predictable to keep as an icon: no scripts, no event handlers, no links to
/// outside files, and a numeric size so AppKit draws it properly. Icon libraries (Iconify, svgl,
/// thesvg) use `width="1em"`, which AppKit would read as a tiny or empty image.
enum SVGIcon {
    /// Detailed emblems (e.g. the Emblem of India) run to a few hundred KB; much bigger is an illustration.
    static let maxBytes = 1_000_000

    static func looksLikeSVG(_ data: Data) -> Bool {
        guard let head = String(data: data.prefix(1024), encoding: .utf8)?.lowercased() else { return false }
        return head.contains("<svg")
    }

    /// Some "SVG" logos are just a bitmap wrapped in an `<image>` tag. Returns that bitmap, so it's
    /// treated as the picture it is (and isn't refused for being a huge SVG).
    static func embeddedBitmap(_ data: Data) -> Data? {
        guard let s = String(data: data, encoding: .utf8) else { return nil }
        let lower = s.lowercased()
        // Only a plain wrapper: one image, no real drawing.
        guard lower.components(separatedBy: "<image").count == 2,
              !["<path", "<circle", "<rect", "<polygon", "<ellipse", "<text", "<g "].contains(where: lower.contains),
              let r = s.range(of: #"data:image/(png|jpe?g|webp|gif);base64,[A-Za-z0-9+/=\s]+"#, options: .regularExpression)
        else { return nil }
        let uri = s[r]
        guard let comma = uri.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }

    static func sanitize(_ data: Data) -> Data? {
        guard data.count <= maxBytes, var s = String(data: data, encoding: .utf8), s.lowercased().contains("<svg") else { return nil }

        func remove(_ pattern: String) {
            s = s.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        remove(#"<\?xml-stylesheet[^>]*>"#)
        remove(#"<!DOCTYPE[^>\[]*(\[[^\]]*\])?>"#)            // no entity tricks
        remove(#"<script\b[\s\S]*?</script\s*>"#)
        remove(#"<script\b[^>]*/>"#)
        remove(#"<foreignObject\b[\s\S]*?</foreignObject\s*>"#)
        remove(#"\son[a-z]+\s*=\s*("[^"]*"|'[^']*')"#)       // onload=, onclick=…
        // Links may only point inside the file (#id) or to embedded images.
        remove(#"\s(xlink:)?href\s*=\s*("(?!#|data:image/)[^"]*"|'(?!#|data:image/)[^']*')"#)
        remove(#"url\(\s*['"]?(?!#)[^)]*\)"#)                // url(http…) in styles; url(#grad) stays
        remove(#"@import[^;]*;"#)

        // The root element gets a numeric size taken from its viewBox.
        guard let root = s.range(of: #"<svg\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var tag = String(s[root])
        var w = 512.0, h = 512.0
        if let vb = tag.range(of: #"viewBox\s*=\s*["']([^"']+)["']"#, options: [.regularExpression, .caseInsensitive]) {
            let nums = tag[vb].replacingOccurrences(of: #"viewBox\s*=\s*["']"#, with: "", options: [.regularExpression, .caseInsensitive])
                .split(whereSeparator: { " ,\"'".contains($0) }).compactMap { Double($0) }
            if nums.count == 4, nums[2] > 0, nums[3] > 0 {
                let scale = 512 / max(nums[2], nums[3])
                w = (nums[2] * scale).rounded(); h = (nums[3] * scale).rounded()
            }
        } else if let ow = number(of: "width", in: tag), let oh = number(of: "height", in: tag), ow > 0, oh > 0 {
            tag = tag.replacingOccurrences(of: "<svg", with: "<svg viewBox=\"0 0 \(ow) \(oh)\"", options: .caseInsensitive)
            let scale = 512 / max(ow, oh)
            w = (ow * scale).rounded(); h = (oh * scale).rounded()
        }
        for attr in ["width", "height"] {
            tag = tag.replacingOccurrences(of: #"\s\#(attr)\s*=\s*("[^"]*"|'[^']*')"#, with: "", options: [.regularExpression, .caseInsensitive])
        }
        tag = tag.replacingOccurrences(of: "<svg", with: "<svg width=\"\(Int(w))\" height=\"\(Int(h))\"", options: .caseInsensitive,
                                       range: tag.range(of: "<svg", options: .caseInsensitive))
        s.replaceSubrange(root, with: tag)
        return Data(s.utf8)
    }

    private static func number(of attr: String, in tag: String) -> Double? {
        guard let r = tag.range(of: #"\s\#(attr)\s*=\s*["']\s*[0-9.]+(px)?\s*["']"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return Double(tag[r].filter { $0.isNumber || $0 == "." })
    }
}
