import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Moves 2FA codes to another authenticator: QR codes on screen (nothing written to disk), or a text file.
struct OTPExportSheet: View {
    @Environment(\.themeAccent) private var accent
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom

    enum Mode: Hashable { case single, google, file }

    @State private var mode: Mode = .single
    @State private var entries: [OTPExport.Entry] = []
    @State private var selected: Set<UUID> = []
    @State private var unlocked = false
    @State private var index = 0
    @State private var qr: [String: NSImage] = [:]
    @State private var error: String?
    @State private var savedFile: URL?
    @State private var trashMessage: String?
    /// Previews only: show the codes without Touch ID.
    var previewUnlocked = false

    private var chosen: [OTPExport.Entry] { entries.filter { selected.contains($0.itemID) } }
    private var googleLinks: [String] { OTPExport.migrationLinks(chosen) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14 * zoom) {
            HStack(spacing: 10 * zoom) {
                IconTile(symbol: "lock.badge.clock.fill", color: .green, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export Authenticator Codes").zFont(.title2, weight: .bold)
                    Text("Add your 2FA codes to another authenticator app. Asterism keeps its copy.")
                        .zFont(.callout).foregroundStyle(.secondary)
                }
            }
            ZSegmented(selection: $mode, options: [(Mode.single, "One QR per Account", nil),
                                                    (.google, "Google Authenticator", nil),
                                                    (.file, "Text File", nil)])
            HStack(alignment: .top, spacing: 16 * zoom) {
                accountList.zFrame(width: 300)
                Group {
                    if entries.isEmpty {
                        placeholder("No 2FA codes saved yet", "Add codes with Import Authenticator Codes or an item's 2FA field.")
                    } else if chosen.isEmpty {
                        placeholder("Nothing selected", "Tick the accounts to export on the left.")
                    } else if mode == .file {
                        filePanel
                    } else if !unlocked {
                        lockedPanel
                    } else if mode == .single {
                        singlePanel
                    } else {
                        googlePanel
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12 * zoom, style: .continuous))
            }
            if let error { Label(error, systemImage: "xmark.octagon.fill").zFont(.callout).foregroundStyle(.red) }
            HStack {
                Label("Anyone who sees these QR codes can make your codes. Don't share your screen or take screenshots.",
                      systemImage: "eye.trianglebadge.exclamationmark")
                    .zFont(.caption).foregroundStyle(.orange)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 820, idealWidth: 900, minHeight: 620, idealHeight: 700)
        .onAppear {
            entries = OTPExport.entries(store.contents)
            selected = Set(entries.map(\.itemID))
            unlocked = previewUnlocked
        }
        .onDisappear { qr = [:]; unlocked = false }
        .onChange(of: mode) { index = 0 }
        .onChange(of: selected) { index = 0 }
    }

    // MARK: List

    private var accountList: some View {
        VStack(alignment: .leading, spacing: 8 * zoom) {
            HStack {
                Button("All") { selected = Set(entries.map(\.itemID)) }.buttonStyle(.zCompact)
                Button("None") { selected = [] }.buttonStyle(.zCompact)
                Spacer()
                Text("\(chosen.count) of \(entries.count)").zFont(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2 * zoom) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { _, e in
                        let on = selected.contains(e.itemID)
                        let current = unlocked && mode == .single && chosen.indices.contains(index) && chosen[index].itemID == e.itemID
                        HStack(spacing: 8 * zoom) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                .onTapGesture { if on { selected.remove(e.itemID) } else { selected.insert(e.itemID) } }
                            EntryIcon(target: .other(e.itemID), size: 22) { IconTile(symbol: "key.fill", color: .gray, size: 22) }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(e.account.displayIssuer).zFont(.callout, weight: .medium).lineLimit(1)
                                if !e.account.name.isEmpty {
                                    Text(e.account.name).zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            if mode == .google && !e.googleCompatible {
                                Badge(text: "\(e.account.period)s", color: .gray).help("Google Authenticator only supports 30-second codes")
                            }
                        }
                        .padding(.horizontal, 8 * zoom).padding(.vertical, 5 * zoom)
                        .background(current ? accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6 * zoom))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let i = chosen.firstIndex(where: { $0.itemID == e.itemID }), mode == .single { index = i }
                            else if on { selected.remove(e.itemID) } else { selected.insert(e.itemID) }
                        }
                    }
                }
            }
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
        }
    }

    // MARK: Panels

    private func placeholder(_ title: String, _ text: String) -> some View {
        VStack(spacing: 6 * zoom) {
            Text(title).zFont(.headline)
            Text(text).zFont(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24 * zoom)
    }

    private var lockedPanel: some View {
        VStack(spacing: 14 * zoom) {
            Image(systemName: "qrcode").zFont(size: 54).foregroundStyle(.secondary)
            Text(mode == .single ? "Scan one QR code per account with your phone's authenticator app."
                                 : "Google Authenticator → ＋ → Scan a QR code. Each code adds up to 8 accounts at once.")
                .zFont(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360 * zoom)
            Button("Show QR Codes…") { Task { await unlock() } }.buttonStyle(.zProminent)
        }
        .padding(24 * zoom)
    }

    private var singlePanel: some View {
        let i = min(index, chosen.count - 1)
        let e = chosen[i]
        return VStack(spacing: 12 * zoom) {
            Text(e.account.displayIssuer).zFont(.title3, weight: .semibold)
            if !e.account.name.isEmpty { Text(e.account.name).zFont(.callout).foregroundStyle(.secondary) }
            qrImage(e.account.uri)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if let t = e.account.totp {
                    let code = t.code(at: ctx.date)
                    Text("After scanning, your phone should show \(code.prefix(3)) \(code.dropFirst(3))")
                        .zFont(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            pager(i, chosen.count, "account")
        }
        .padding(18 * zoom)
    }

    private var googlePanel: some View {
        let links = googleLinks
        let skipped = chosen.count - chosen.filter(\.googleCompatible).count
        return VStack(spacing: 12 * zoom) {
            if links.isEmpty {
                placeholder("None of these work in Google Authenticator", "It only supports 30-second codes. Use One QR per Account with another app.")
            } else {
                let i = min(index, links.count - 1)
                Text("Google Authenticator → ＋ → Scan a QR code").zFont(.callout, weight: .semibold)
                qrImage(links[i])
                Text("Adds up to 8 accounts per code. Scan each one.").zFont(.caption).foregroundStyle(.secondary)
                if skipped > 0 {
                    Text("\(skipped) account\(skipped == 1 ? "" : "s") left out: Google Authenticator only does 30-second codes.")
                        .zFont(.caption).foregroundStyle(.orange)
                }
                pager(i, links.count, "code")
            }
        }
        .padding(18 * zoom)
    }

    private var filePanel: some View {
        VStack(alignment: .leading, spacing: 12 * zoom) {
            Text("A text file with one otpauth:// link per account").zFont(.headline)
            Text("2FAS, Aegis, Ente Auth, Bitwarden, Proton Pass and most other apps can import this. Google and Microsoft Authenticator can't, so use the QR codes for those.")
                .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Label("The file holds the secret keys unencrypted. Import it, then delete it.", systemImage: "exclamationmark.triangle.fill")
                .zFont(.callout).foregroundStyle(.orange)
            if let savedFile {
                Text(savedFile.path).zFont(.caption, design: .monospaced).foregroundStyle(.secondary).textSelection(.enabled)
                if let trashMessage { Text(trashMessage).zFont(.callout).foregroundStyle(.secondary) }
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([savedFile]) }.buttonStyle(.zBordered)
                    Button("Move File to Trash", action: trash).buttonStyle(.zBordered).disabled(trashMessage != nil)
                }
            } else {
                Button("Save \(chosen.count) Link\(chosen.count == 1 ? "" : "s")…") { Task { await saveFile() } }.buttonStyle(.zProminent)
            }
            Spacer()
        }
        .padding(20 * zoom)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pager(_ i: Int, _ count: Int, _ noun: String) -> some View {
        HStack(spacing: 12 * zoom) {
            Button { index = max(0, i - 1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.zBordered).disabled(i == 0).keyboardShortcut(.leftArrow, modifiers: [])
            Text("\(noun.capitalized) \(i + 1) of \(count)").zFont(.callout).monospacedDigit()
            Button { index = min(count - 1, i + 1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.zBordered).disabled(i >= count - 1).keyboardShortcut(.rightArrow, modifiers: [])
        }
    }

    private func qrImage(_ text: String) -> some View {
        let image = qr[text] ?? DocImageIO.qrPNG(text).flatMap(NSImage.init(data:))
        return Group {
            if let image {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                    .zFrame(width: 300, height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 8 * zoom))
                    .onAppear { if qr[text] == nil { qr[text] = image } }
            } else {
                Text("Couldn't make the QR code.").foregroundStyle(.red)
            }
        }
    }

    // MARK: Actions

    private func unlock() async {
        do {
            let context = try await Biometrics.authenticate(reason: "show your 2FA codes as QR codes")
            context.invalidate()
            unlocked = true
            error = nil
            store.update(log: "Showed \(chosen.count) authenticator codes for export") { _ in }
        } catch {
            self.error = "Touch ID is needed to show the codes."
        }
    }

    private func saveFile() async {
        error = nil
        do {
            let context = try await Biometrics.authenticate(reason: "export your 2FA codes to a file")
            context.invalidate()
        } catch {
            self.error = "Touch ID is needed to export the codes."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Authenticator Codes \(Date().formatted(.iso8601.year().month().day())).txt"
        panel.message = "This file will hold your 2FA secret keys unencrypted. Delete it after importing."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(OTPExport.linksText(chosen).utf8).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            store.update(log: "Exported \(chosen.count) authenticator codes to a file") { _ in }
            savedFile = url
            trashMessage = nil
        } catch {
            self.error = "Couldn't save: \(error.localizedDescription)"
        }
    }

    private func trash() {
        guard let savedFile else { return }
        do {
            try FileManager.default.trashItem(at: savedFile, resultingItemURL: nil)
            trashMessage = "✓ Moved to Trash. Empty the Trash to finish."
        } catch {
            trashMessage = "Couldn't move it. Please delete it in Finder."
            NSWorkspace.shared.activateFileViewerSelecting([savedFile])
        }
    }
}
