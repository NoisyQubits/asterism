import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Draws a saved website icon as a tile the same shape as `IconTile`.
struct SiteIconTile: View {
    let icon: SiteIcon
    var size: CGFloat = 28
    @Environment(\.uiScale) private var zoom
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = size * zoom
        let shape = RoundedRectangle(cornerRadius: s * 0.24, style: .continuous)
        Group {
            if let image = Self.image(icon) {
                if icon.fullBleed {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                } else {
                    // Small transparent favicons sit on a light tile, like Safari's.
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .padding(s * (icon.sourcePixels <= 32 ? 0.22 : 0.17))
                        .frame(width: s, height: s)       // wide logos still get a full white tile
                        .background(Color.white)
                }
            }
        }
        .frame(width: s, height: s)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.1), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    private static let cache = NSCache<NSData, NSImage>()

    static func image(_ icon: SiteIcon) -> NSImage? {
        let source = icon.svg ?? icon.png
        let key = source as NSData
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: source) ?? NSImage(data: icon.png) else { return nil }
        // Vectors get a large nominal size, so SwiftUI rasterises them sharply and scales down.
        if icon.isVector { image.size = NSSize(width: 512, height: 512 * image.size.height / max(image.size.width, 1)) }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// A vault entry's icon: its website's icon when there is a sharp one; for a website login
/// without one, its initials; otherwise the usual symbol tile.
struct EntryIcon<Fallback: View>: View {
    let target: VaultTarget
    var size: CGFloat = 28
    @ViewBuilder let fallback: Fallback
    @EnvironmentObject private var store: VaultStore

    var body: some View {
        if let icon = store.contents.siteIcon(for: target) {
            SiteIconTile(icon: icon, size: size)
        } else if case .other(let id) = target,
                  let item = store.contents.otherItems.first(where: { $0.id == id }),
                  !item.title.isEmpty, !store.contents.iconSite(for: target).isEmpty {
            InitialsBadge(name: item.title, size: size)
        } else {
            fallback
        }
    }
}

// MARK: - Changing one icon

extension View {
    /// Right-click menu and drop target for a detail page's big icon.
    func siteIconEditing(_ target: VaultTarget) -> some View {
        modifier(SiteIconEditing(target: target))
    }
}

private struct SiteIconEditing: ViewModifier {
    @Environment(\.themeAccent) private var accent
    let target: VaultTarget
    @EnvironmentObject private var store: VaultStore
    @ObservedObject private var loader = SiteIconLoader.shared
    @State private var dropping = false

    func body(content: Content) -> some View {
        let site = store.contents.iconSite(for: target)
        if site.isEmpty {
            content
        } else {
            let saved = store.contents.siteIcons[site]
            content
                .overlay {
                    if dropping {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(accent, lineWidth: 3).padding(-4)
                    }
                }
                .contextMenu {
                    Button { loader.run(store: store, only: [site]) } label: {
                        Label(saved == nil || saved!.isEmpty ? "Get Icon from \(site)" : "Refresh Icon from \(site)", systemImage: "arrow.down.circle")
                    }
                    .disabled(loader.running)
                    Button { SiteIconActions.chooseImage(site: site, store: store) } label: { Label("Choose Image…", systemImage: "photo") }
                    Button { SiteIconActions.pasteImage(site: site, store: store) } label: { Label("Paste Image", systemImage: "doc.on.clipboard") }
                        .disabled(!SiteIconActions.canPaste)
                    if let saved, !saved.isEmpty {
                        Divider()
                        Button(role: .destructive) { SiteIconActions.remove(site: site, store: store) } label: {
                            Label("Remove Icon", systemImage: "xmark.circle")
                        }
                    }
                }
                .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { providers in
                    SiteIconActions.load(providers, site: site, store: store)
                }
                .help("Right-click to change the icon, or drop an image here")
        }
    }
}

/// Setting one website's icon by hand: shared by the right-click menu and Manage Icons.
@MainActor
enum SiteIconActions {
    static func save(_ data: Data, site: String, store: VaultStore) {
        guard var made = SiteIconFetcher.normalize(data, requireSquare: false)?.icon else {
            ToastCenter.shared.show("That image can't be used as an icon", icon: "exclamationmark.triangle.fill")
            return
        }
        made.custom = true
        store.setSiteIcon(made, for: site)
        ToastCenter.shared.show("Icon updated")
    }

    static func chooseImage(site: String, store: VaultStore) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an icon for \(site)"
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        save(data, site: site, store: store)
    }

    static var canPaste: Bool { NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil) }

    static func pasteImage(site: String, store: VaultStore) {
        guard let image = NSPasteboard.general.readObjects(forClasses: [NSImage.self])?.first as? NSImage,
              let data = image.tiffRepresentation else { return }
        save(data, site: site, store: store)
    }

    /// Remembered as "no icon", so Get Icons leaves it alone.
    static func remove(site: String, store: VaultStore) {
        store.setSiteIcon(SiteIcon(custom: true), for: site)
    }

    /// Back to automatic: Get Icons may download one again.
    static func reset(site: String, store: VaultStore) {
        store.setSiteIcon(nil, for: site)
    }

    static func load(_ providers: [NSItemProvider], site: String, store: VaultStore) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, let data = try? Data(contentsOf: url) else { return }
                Task { @MainActor in save(data, site: site, store: store) }
            }
            return true
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            guard let data else { return }
            Task { @MainActor in save(data, site: site, store: store) }
        }
        return true
    }
}

// MARK: - Settings

struct SiteIconSettings: View {
    @EnvironmentObject private var store: VaultStore
    @ObservedObject private var loader = SiteIconLoader.shared
    @State private var confirmRemove = false
    @State private var folderMessage: String?
    @State private var showManager = false

    var body: some View {
        let sites = store.contents.iconSites.map(\.site)
        let have = sites.filter { store.contents.siteIcons[$0]?.isUsable ?? false }
        Section {
            HStack(spacing: 10) {
                IconStrip(sites: have)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sites.isEmpty ? "No websites saved yet" : "Icons for \(have.count) of \(sites.count) websites")
                        .zFont(.body, weight: .medium)
                    if loader.running {
                        Text("Downloading \(loader.done) of \(loader.total)…").zFont(.caption).foregroundStyle(.secondary)
                    } else if let result = loader.lastResult {
                        Text(result).zFont(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if loader.running {
                    ProgressView(value: Double(loader.done), total: Double(max(loader.total, 1)))
                        .progressViewStyle(.circular).controlSize(.small)
                }
            }
            HStack {
                Button { loader.run(store: store) } label: { Label("Get Icons", systemImage: "arrow.down.circle") }
                    .buttonStyle(.zProminent)
                Button { loader.run(store: store, refresh: true) } label: { Label("Refresh All", systemImage: "arrow.clockwise") }
                    .buttonStyle(.zBordered)
                Spacer()
                Button(role: .destructive) { confirmRemove = true } label: { Text("Remove All") }
                    .buttonStyle(.zBordered)
                    .disabled(store.contents.siteIcons.isEmpty)
            }
            .disabled(loader.running || sites.isEmpty)
            HStack {
                Button { showManager = true } label: { Label("Manage Icons…", systemImage: "square.grid.2x2") }
                    .buttonStyle(.zBordered)
                Button { exportFolder() } label: { Label("Export to Folder…", systemImage: "folder") }
                    .buttonStyle(.zBordered)
                Button { importFolder() } label: { Label("Import from Folder…", systemImage: "square.and.arrow.down.on.square") }
                    .buttonStyle(.zBordered)
                Spacer()
            }
            .disabled(loader.running || sites.isEmpty)
            if let folderMessage {
                Text(folderMessage).zFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            SectionHeader(title: "Website Icons", icon: "app.dashed")
        } footer: {
            Text("Asterism goes online only when you click Get Icons. It downloads each saved website's own icon, straight from that website. Only website addresses are sent, never anything else from your vault, and no cookies. It prefers SVG icons, which are sharp at any size; other icons smaller than 256 px aren't used, and those sites show initials. Icons you add yourself (right-click, or Import from Folder) always replace downloaded ones, and Get Icons never changes them. Icons are stored encrypted in your vault. To use your own image, right-click an icon on a password or bank page, or export the icons to a folder, replace the files and import them back.")
                .zFont(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showManager) { SiteIconManagerSheet() }
        .confirmationDialog("Remove all website icons?", isPresented: $confirmRemove) {
            Button("Remove All Icons", role: .destructive) { store.removeAllSiteIcons() }
        } message: {
            Text("Items go back to their symbol tiles. You can download the icons again at any time.")
        }
    }

    private func exportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose where to save a \"Asterism Icons\" folder. Each icon is saved as <website>.png, or .svg when it's a vector."
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        let folder = dir.appendingPathComponent("Asterism Icons", isDirectory: true)
        do {
            let r = try SiteIconFolder.export(store.contents, to: folder)
            folderMessage = "Saved \(r.written) icon\(r.written == 1 ? "" : "s") to \(folder.path)."
                + (r.missing.isEmpty ? "" : " \(r.missing.count) website\(r.missing.count == 1 ? " has" : "s have") no icon yet: they're listed in README.txt with the file name to use.")
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            folderMessage = "Couldn't export: \(error.localizedDescription)"
        }
    }

    private func importFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Import"
        panel.message = "Choose the folder with your icons, named like github.com.png or github.com.svg."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let r = SiteIconFolder.read(folder, contents: store.contents)
        if !r.icons.isEmpty {
            store.update(log: "Imported \(r.icons.count) website icons from a folder") { c in
                for (site, icon) in r.icons { c.siteIcons[site] = icon }
            }
        }
        var parts = [r.icons.isEmpty ? "No new or changed icons found." : "Imported \(r.icons.count) icon\(r.icons.count == 1 ? "" : "s")."]
        if r.unchanged > 0 { parts.append("\(r.unchanged) unchanged.") }
        if !r.unknownNames.isEmpty { parts.append("Names that don't match a saved website: \(r.unknownNames.joined(separator: ", ")).") }
        if !r.unreadable.isEmpty { parts.append("Couldn't read: \(r.unreadable.joined(separator: ", ")).") }
        folderMessage = parts.joined(separator: " ")
        if !r.icons.isEmpty { ToastCenter.shared.show("Imported \(r.icons.count) icon\(r.icons.count == 1 ? "" : "s")") }
    }
}

/// A few overlapping icons, as a preview of what's been downloaded.
private struct IconStrip: View {
    let sites: [String]
    @EnvironmentObject private var store: VaultStore
    @Environment(\.uiScale) private var zoom

    var body: some View {
        let icons = sites.prefix(4).compactMap { store.contents.siteIcons[$0] }.filter(\.isUsable)
        if icons.isEmpty {
            IconTile(symbol: "app.dashed", color: .gray, size: 28)
        } else {
            HStack(spacing: -10 * zoom) {
                ForEach(Array(icons.enumerated()), id: \.offset) { _, icon in
                    SiteIconTile(icon: icon, size: 28)
                        .background(RoundedRectangle(cornerRadius: 7 * zoom, style: .continuous).fill(.background))
                }
            }
        }
    }
}
