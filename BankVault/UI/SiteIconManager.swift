import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Every website in the vault with its icon, set one by one: choose, paste or drop an image.
struct SiteIconManagerSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    @ObservedObject private var loader = SiteIconLoader.shared

    enum Filter: Hashable { case all, missing, yours }
    @State private var filter: Filter = .all
    @State private var search = ""

    struct Entry: Identifiable {
        let site: String
        let names: [String]
        var id: String { site }
    }

    /// Websites with the entries (passwords and banks) that use them.
    private var entries: [Entry] {
        let c = store.contents
        var names: [String: [String]] = [:]
        for item in c.otherItems {
            let site = c.iconSite(for: .other(item.id))
            if !site.isEmpty { names[site, default: []].append(item.title.isEmpty ? site : item.title) }
        }
        for bank in c.banks {
            let site = c.iconSite(for: .bank(bank.id))
            if !site.isEmpty { names[site, default: []].append(bank.name.isEmpty ? bank.nickname : bank.name) }
        }
        return c.iconSites.map { Entry(site: $0.site, names: Array(Set(names[$0.site] ?? [])).sorted()) }
            .sorted { ($0.names.first ?? $0.site).lowercased() < ($1.names.first ?? $1.site).lowercased() }
    }

    private func icon(_ site: String) -> SiteIcon? { store.contents.siteIcons[site] }

    private var visible: [Entry] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return entries.filter { e in
            let i = icon(e.site)
            switch filter {
            case .all: break
            case .missing: if i?.isUsable == true { return false }
            case .yours: if i?.custom != true || i?.isEmpty == true { return false }
            }
            return q.isEmpty || e.site.contains(q) || e.names.contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        let all = entries
        let missing = all.filter { icon($0.site)?.isUsable != true }.count
        let yours = all.filter { icon($0.site)?.custom == true && icon($0.site)?.isEmpty == false }.count
        VStack(alignment: .leading, spacing: 12 * zoom) {
            HStack(spacing: 10 * zoom) {
                IconTile(symbol: "square.grid.2x2.fill", color: .blue, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Website Icons").zFont(.title2, weight: .bold)
                    Text("Set each icon yourself: Choose an image file, Paste one you copied, or drop an image on a row. Your icons are never replaced by Get Icons.")
                        .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                ZSegmented(selection: $filter, options: [(Filter.all, "All \(all.count)", nil),
                                                         (.missing, "No Icon \(missing)", nil),
                                                         (.yours, "Yours \(yours)", nil)])
                Spacer()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).zFrame(width: 200)
            }
            ScrollView {
                LazyVStack(spacing: 4 * zoom) {
                    ForEach(visible) { e in
                        IconManagerRow(entry: e)
                    }
                    if visible.isEmpty {
                        Text("Nothing here.").zFont(.callout).foregroundStyle(.secondary).padding(30 * zoom)
                    }
                }
                .padding(6 * zoom)
            }
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
            HStack {
                Text("Downloaded icons must be SVG or at least 256 px. Square images of 256 px or more look best.")
                    .zFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 720, idealWidth: 820, minHeight: 560, idealHeight: 720)
    }
}

private struct IconManagerRow: View {
    @Environment(\.themeAccent) private var accent
    let entry: SiteIconManagerSheet.Entry
    @EnvironmentObject private var store: VaultStore
    @ObservedObject private var loader = SiteIconLoader.shared
    @Environment(\.uiScale) private var zoom
    @State private var dropping = false

    var body: some View {
        let icon = store.contents.siteIcons[entry.site]
        let usable = icon?.isUsable == true
        HStack(spacing: 12 * zoom) {
            Group {
                if let icon, usable {
                    SiteIconTile(icon: icon, size: 40)
                } else {
                    InitialsBadge(name: entry.names.first ?? entry.site, size: 40)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.names.isEmpty ? entry.site : entry.names.joined(separator: ", "))
                    .zFont(.body, weight: .medium).lineLimit(1)
                HStack(spacing: 6 * zoom) {
                    Text(entry.site).zFont(.caption, design: .monospaced).foregroundStyle(.secondary)
                    status(icon)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Choose…") { SiteIconActions.chooseImage(site: entry.site, store: store) }.buttonStyle(.zCompact)
            Button("Paste") { SiteIconActions.pasteImage(site: entry.site, store: store) }
                .buttonStyle(.zCompact).disabled(!SiteIconActions.canPaste)
            Menu {
                if !BrowserSite.isAddress(entry.site) {
                    Button { loader.run(store: store, only: [entry.site]) } label: {
                        Label("Get from \(entry.site)", systemImage: "arrow.down.circle")
                    }
                    .disabled(loader.running)
                }
                if let icon, !icon.isEmpty {
                    Button(role: .destructive) { SiteIconActions.remove(site: entry.site, store: store) } label: {
                        Label("Remove Icon", systemImage: "xmark.circle")
                    }
                }
                if icon?.custom == true {
                    Button { SiteIconActions.reset(site: entry.site, store: store) } label: {
                        Label("Back to Automatic", systemImage: "arrow.uturn.backward")
                    }
                }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 10 * zoom).padding(.vertical, 6 * zoom)
        .background(dropping ? accent.opacity(0.15) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous))
        .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { providers in
            SiteIconActions.load(providers, site: entry.site, store: store)
        }
    }

    @ViewBuilder private func status(_ icon: SiteIcon?) -> some View {
        if let icon, icon.custom {
            if icon.isEmpty { Badge(text: "Removed", color: .gray) } else { Badge(text: icon.isVector ? "Yours · SVG" : "Yours", color: .blue) }
        } else if let icon, icon.isUsable {
            Badge(text: icon.isVector ? "From website · SVG" : "From website", color: .green)
        } else if let icon, !icon.isEmpty {
            Badge(text: "Too small (\(icon.sourcePixels) px)", color: .orange)
        } else if BrowserSite.isAddress(entry.site) {
            Badge(text: "Intranet: add your own", color: .gray)
        } else {
            Badge(text: "No icon", color: .gray)
        }
    }
}
