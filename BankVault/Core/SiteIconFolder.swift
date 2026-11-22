import Foundation

/// Round-trips website icons through a folder of `<site>.png` files, so the owner can swap
/// in their own images with any editor and bring them back in one go.
enum SiteIconFolder {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tif", "tiff", "gif", "bmp", "icns", "svg", "pdf"]

    struct ExportResult { var written: Int; var missing: [String] }
    struct ImportResult {
        var icons: [String: SiteIcon] = [:]
        var unchanged = 0
        var unknownNames: [String] = []
        var unreadable: [String] = []
    }

    static func export(_ c: VaultContents, to folder: URL) throws -> ExportResult {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written = 0
        var missing: [String] = []
        for site in c.iconSites.map(\.site).sorted() {
            if let icon = c.siteIcons[site], icon.isUsable {
                if let svg = icon.svg, !svg.isEmpty {
                    try svg.write(to: folder.appendingPathComponent("\(site).svg"), options: .atomic)
                } else {
                    try icon.png.write(to: folder.appendingPathComponent("\(site).png"), options: .atomic)
                }
                written += 1
            } else {
                missing.append(site)
            }
        }
        var readme = """
        Asterism website icons

        Each file is named after a website, e.g. github.com.png.
        To change an icon, replace its file with your own image, keeping the name
        (SVG is best: it stays sharp. PNG, JPG, HEIC, WebP or PDF also work; square, 256 px or larger).
        Then in Asterism: Settings → Website Icons → Import from Folder… and choose this folder.
        Only new or changed files are imported. Get Icons never replaces icons you import.

        """
        if !missing.isEmpty {
            readme += "\nThese websites have no icon yet. Add an image with this file name:\n"
            readme += missing.map { "  \($0).png" }.joined(separator: "\n") + "\n"
        }
        try Data(readme.utf8).write(to: folder.appendingPathComponent("README.txt"), options: .atomic)
        return ExportResult(written: written, missing: missing)
    }

    static func read(_ folder: URL, contents c: VaultContents) -> ImportResult {
        var result = ImportResult()
        let sites = Set(c.iconSites.map(\.site))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where imageExtensions.contains(file.pathExtension.lowercased()) {
            let site = file.deletingPathExtension().lastPathComponent.lowercased().trimmingCharacters(in: .whitespaces)
            guard sites.contains(site) else { result.unknownNames.append(file.lastPathComponent); continue }
            guard let data = try? Data(contentsOf: file) else { result.unreadable.append(file.lastPathComponent); continue }
            if let current = c.siteIcons[site],
               current.png == data || (current.svg != nil && current.svg == SVGIcon.sanitize(data)) {
                result.unchanged += 1; continue
            }
            guard let made = SiteIconFetcher.normalize(data, requireSquare: false) else {
                result.unreadable.append(file.lastPathComponent); continue
            }
            var icon = made.icon
            icon.custom = true
            result.icons[site] = icon
        }
        return result
    }
}
