import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// Moves 2FA codes from an authenticator app into the vault: scan Google Authenticator's
/// transfer QR with the Mac's camera, pick screenshots, open a backup file, or paste links.
struct AuthenticatorImportSheet: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom

    struct Row: Identifiable {
        var id: UUID { account.id }
        var account: OTPAccount
        var selected: Bool
        var target: OTPImport.Target
        var status: OTPImport.Status
        /// The same site and user name appear more than once on the phone.
        var onPhoneTwice = false
        var isSaved: Bool { if case .saved = status { true } else { false } }
    }

    enum Filter: Hashable { case all, missing, different, saved }

    /// What the check found, kept for the last screen.
    struct Report {
        var imported = 0
        var alreadySaved = 0
        var notNeeded: [String] = []
        var incompleteTransfer: String?
        var counterBased = 0
    }

    @State private var rows: [Row] = []
    @State private var scanning = false
    @State private var message: String?
    @State private var problem: String?
    @State private var batchesSeen: Set<Int> = []
    @State private var batchSize = 0
    @State private var skippedCounter = 0
    @State private var files: [URL] = []
    @State private var seenPayloads: Set<String> = []
    @State private var report: Report?
    @State private var filter: Filter = .all
    @State private var trashMessage: String?
    /// Text read as soon as the sheet opens (used for previews).
    var initialText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14 * zoom) {
            if let report {
                done(report)
            } else {
                header
                sources
                if scanning {
                    QRCameraView { payload in read(payload, from: "camera") }
                        .frame(height: 230 * zoom)
                        .clipShape(RoundedRectangle(cornerRadius: 12 * zoom, style: .continuous))
                }
                status
                if rows.isEmpty {
                    if !scanning { instructions }
                    Spacer(minLength: 0)
                } else {
                    review
                }
                footer
            }
        }
        .padding(24 * zoom)
        .zSheetFrame(minWidth: 680, idealWidth: 760, minHeight: 600, idealHeight: 720)
        .onAppear { if let initialText, rows.isEmpty { read(initialText, from: "clipboard") } }
        .onDisappear { scanning = false }
    }

    // MARK: Top

    private var header: some View {
        HStack(spacing: 10 * zoom) {
            IconTile(symbol: "lock.badge.clock.fill", color: .indigo, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Import Authenticator Codes").zFont(.title2, weight: .bold)
                Text("Your 2FA codes will show on each item, in Quick Access and in the copy bar.")
                    .zFont(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var sources: some View {
        HStack(spacing: 8 * zoom) {
            Button {
                scanning.toggle()
            } label: {
                Label(scanning ? "Stop Camera" : "Scan with Camera", systemImage: scanning ? "video.slash" : "camera.viewfinder")
            }
            .buttonStyle(.zProminent)
            Button(action: chooseImages) { Label("Choose Screenshots…", systemImage: "photo") }
                .buttonStyle(.zBordered)
            Button(action: chooseFile) { Label("Open Backup File…", systemImage: "doc") }
                .buttonStyle(.zBordered)
            Button(action: paste) { Label("Paste", systemImage: "doc.on.clipboard") }
                .buttonStyle(.zBordered)
        }
    }

    @ViewBuilder private var status: some View {
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .zFont(.callout).foregroundStyle(.orange)
        }
        if batchSize > 1 {
            let missing = (1...batchSize).filter { !batchesSeen.contains($0) }
            Label(missing.isEmpty ? "All \(batchSize) Google Authenticator QR codes read."
                                  : "Google Authenticator QR \(batchesSeen.count) of \(batchSize) read. Tap Next on your phone and scan QR \(missing.map(String.init).joined(separator: ", ")).",
                  systemImage: missing.isEmpty ? "checkmark.circle.fill" : "qrcode")
                .zFont(.callout)
                .foregroundStyle(missing.isEmpty ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
        } else if let message {
            Label(message, systemImage: "checkmark.circle.fill").zFont(.callout).foregroundStyle(.green)
        }
    }

    private var instructions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10 * zoom) {
                howTo("Google Authenticator", "On your phone: ☰ menu → Transfer accounts → Export accounts → select all → Next. Hold the QR code up to the Mac's camera, or screenshot it and choose the screenshot. Big lists show several QR codes; read each one.")
                howTo("Aegis", "Settings → Import & Export → Export, format Aegis (.json), with encryption turned off. Then Open Backup File.")
                howTo("2FAS", "Settings → 2FAS Backup → Export to file, without a password. Then Open Backup File.")
                howTo("Ente Auth, Bitwarden, Proton Pass and others", "Export as plain text or JSON containing otpauth:// links, then Open Backup File or Paste.")
                howTo("Microsoft Authenticator and Authy", "These don't let you export. On each website, turn two-step verification off and on again (or \"change authenticator app\"), and paste the setup key or otpauth:// link here.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14 * zoom)
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
    }

    private func howTo(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).zFont(.body, weight: .semibold)
            Text(text).zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Review

    private func isMissing(_ r: Row) -> Bool {
        switch r.status { case .missing, .noLogin: true; default: false }
    }
    private func isDifferent(_ r: Row) -> Bool {
        if case .differentCode = r.status { true } else { false }
    }

    private var review: some View {
        let missing = rows.filter(isMissing).count
        let different = rows.filter(isDifferent).count
        let saved = rows.filter(\.isSaved).count
        let repeats = rows.filter(\.onPhoneTwice).count
        return VStack(alignment: .leading, spacing: 8 * zoom) {
            HStack {
                Text("\(rows.count) account\(rows.count == 1 ? "" : "s") on your phone").zFont(.headline)
                if skippedCounter > 0 {
                    Text("· \(skippedCounter) counter-based not checked").zFont(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                ZSegmented(selection: $filter, options: [(Filter.all, "All", nil),
                                                         (.missing, "Missing \(missing)", nil),
                                                         (.different, "Different \(different)", nil),
                                                         (.saved, "Saved \(saved)", nil)])
            }
            Text(summary(missing: missing, different: different, saved: saved, repeats: repeats))
                .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(spacing: 6 * zoom) {
                    ForEach($rows) { $row in
                        if shows(row) { ImportRow(row: $row, items: store.contents.otherItems) }
                    }
                }
            }
        }
    }

    private func shows(_ row: Row) -> Bool {
        switch filter {
        case .all: true
        case .missing: isMissing(row)
        case .different: isDifferent(row)
        case .saved: row.isSaved
        }
    }

    private func summary(missing: Int, different: Int, saved: Int, repeats: Int) -> String {
        var parts = ["\(saved) already saved in Asterism", "\(missing) missing"]
        if different > 0 { parts.append("\(different) with a different code saved (sign in to see which one works)") }
        var text = parts.joined(separator: ", ") + "."
        if repeats > 0 { text += " \(repeats) are the same account listed more than once on your phone: usually only the newest works." }
        return text + " Ticked accounts are saved; untick the ones you don't need."
    }

    private var footer: some View {
        let count = rows.filter(\.selected).count
        return HStack {
            if !rows.isEmpty {
                Button("Clear") { reset() }.buttonStyle(.zBordered)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.zBordered).keyboardShortcut(.cancelAction)
            Button(count == 0 ? "Finish Check" : "Save \(count) & Finish", action: performImport)
                .buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
                .disabled(rows.isEmpty)
        }
    }

    private func done(_ r: Report) -> some View {
        let checked = r.incompleteTransfer == nil && r.counterBased == 0
        return VStack(alignment: .leading, spacing: 14 * zoom) {
            Label(r.imported == 0 ? "Check finished" : "Saved \(r.imported) authenticator code\(r.imported == 1 ? "" : "s")",
                  systemImage: checked ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .zFont(.title2, weight: .bold).foregroundStyle(checked ? .green : .orange)
            Text("\(r.alreadySaved + r.imported) code\(r.alreadySaved + r.imported == 1 ? " is" : "s are") now in Asterism.")
            if let incomplete = r.incompleteTransfer {
                Label(incomplete, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if r.counterBased > 0 {
                Label("\(r.counterBased) counter-based code\(r.counterBased == 1 ? " wasn't" : "s weren't") checked. Keep \(r.counterBased == 1 ? "it" : "them") on your phone.",
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if !r.notNeeded.isEmpty {
                VStack(alignment: .leading, spacing: 4 * zoom) {
                    Text("You marked these as not needed. They are not in Asterism, so delete them from your phone only if you're sure:")
                        .zFont(.callout, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                    Text(r.notNeeded.joined(separator: " · ")).zFont(.callout).foregroundStyle(.secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Before removing anything from your phone, sign in to one or two accounts using codes from Asterism to be sure they work.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Keeping your phone's authenticator as well is safer: with everything in one place, anyone who opens your vault has both your passwords and your codes.")
                .zFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !files.isEmpty {
                Text("The screenshots or backup files you chose hold every secret unencrypted:")
                    .zFont(.callout, weight: .semibold).foregroundStyle(.orange)
                ForEach(files, id: \.self) { url in
                    Text(url.path).zFont(.caption, design: .monospaced).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Text("Also delete any copies in Photos (including Recently Deleted) and iCloud on your phone.")
                    .zFont(.callout).foregroundStyle(.secondary)
            }
            if let trashMessage { Text(trashMessage).foregroundStyle(.secondary) }
            Spacer()
            HStack {
                if !files.isEmpty {
                    Button("Move Files to Trash", action: trash).buttonStyle(.zBordered)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.zProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Reading

    private func read(_ text: String, from source: String) {
        // The camera sees the same code many times a second.
        guard !seenPayloads.contains(text) else { return }
        seenPayloads.insert(text)
        let result = OTPImport.parse(text)
        problem = result.problem
        skippedCounter += result.skippedCounterBased
        if let batch = result.googleBatch {
            batchSize = batch.size
            batchesSeen.insert(batch.index)
        }
        var added = 0
        for account in result.accounts where !rows.contains(where: { $0.account.secret == account.secret }) {
            let status = OTPImport.status(of: account, in: store.contents.otherItems)
            switch status {
            case .saved(let id):
                rows.append(Row(account: account, selected: false, target: .item(id), status: status))
            case .differentCode(let id):
                // One of the two codes is stale: leave it to you after checking which one the website accepts.
                rows.append(Row(account: account, selected: false, target: .item(id), status: status))
            case .missing(let id):
                rows.append(Row(account: account, selected: true, target: .item(id), status: status))
            case .noLogin:
                rows.append(Row(account: account, selected: true, target: .newItem, status: status))
            }
            added += 1
        }
        markRepeats()
        if result.accounts.isEmpty && result.problem == nil && result.skippedCounterBased == 0 {
            problem = source == "camera" ? nil : "No authenticator accounts found in the \(source)."
        } else if added > 0 {
            message = "Read \(added) account\(added == 1 ? "" : "s") from the \(source)."
            NSSound(named: "Tink")?.play()
        }
        let missing = batchSize > 1 ? (1...batchSize).filter { !batchesSeen.contains($0) } : []
        if source == "camera", batchSize > 0, missing.isEmpty, added > 0 { scanning = false }
        else if source == "camera", batchSize <= 1, added > 0 { scanning = false }
    }

    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Choose screenshots of your authenticator's export QR codes"
        guard panel.runModal() == .OK else { return }
        var found = false
        for url in panel.urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            let texts = Self.qrTexts(data)
            if !texts.isEmpty { found = true; remember(url) }
            texts.forEach { read($0, from: "screenshot") }
        }
        if !found { problem = "No QR code found in \(panel.urls.count == 1 ? "that picture" : "those pictures")." }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText, .text, UTType(filenameExtension: "2fas") ?? .data, .data]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an unencrypted backup from your authenticator app"
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        remember(url)
        read(text, from: "file")
    }

    private func paste() {
        let pb = NSPasteboard.general
        if let text = pb.string(forType: .string), !text.isEmpty {
            read(text, from: "clipboard")
        } else if let image = NSImage(pasteboard: pb), let tiff = image.tiffRepresentation {
            let texts = Self.qrTexts(tiff)
            if texts.isEmpty { problem = "No QR code found in the copied picture." }
            texts.forEach { read($0, from: "copied picture") }
        } else {
            problem = "The clipboard is empty."
        }
    }

    private func markRepeats() {
        var counts: [String: Int] = [:]
        for row in rows { counts[OTPImport.accountKey(row.account), default: 0] += 1 }
        for i in rows.indices { rows[i].onPhoneTwice = counts[OTPImport.accountKey(rows[i].account), default: 0] > 1 }
    }

    private func remember(_ url: URL) {
        if !files.contains(url) { files.append(url) }
    }

    private func reset() {
        rows = []; seenPayloads = []; batchesSeen = []; batchSize = 0
        skippedCounter = 0; message = nil; problem = nil; filter = .all
    }

    /// Every QR code in a picture.
    static func qrTexts(_ data: Data) -> [String] {
        guard let ci = CIImage(data: data),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return [] }
        return detector.features(in: ci).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    // MARK: Saving

    private func performImport() {
        var attach: [(UUID, String)] = []
        var newItems: [OtherItem] = []
        for row in rows where row.selected {
            switch row.target {
            case .newItem: newItems.append(OTPImport.makeItem(row.account))
            case .item(let id): attach.append((id, row.account.uri))
            }
        }
        scanning = false
        var r = Report()
        r.alreadySaved = rows.filter(\.isSaved).count
        r.notNeeded = rows.filter { !$0.selected && !$0.isSaved }.map { row in
            row.account.name.isEmpty || row.account.issuer.isEmpty ? row.account.displayIssuer : "\(row.account.issuer) (\(row.account.name))"
        }
        r.counterBased = skippedCounter
        if batchSize > 1 {
            let unread = (1...batchSize).filter { !batchesSeen.contains($0) }
            if !unread.isEmpty {
                r.incompleteTransfer = "Only \(batchesSeen.count) of \(batchSize) transfer QR codes were read, so some accounts weren't checked. Don't clear your phone yet."
            }
        }
        if !attach.isEmpty || !newItems.isEmpty {
            guard store.importAuthenticators(attach: attach, newItems: newItems) else { return }
            r.imported = attach.count + newItems.count
        }
        report = r
        rows = []
        seenPayloads = []
    }

    private func trash() {
        var failed: [URL] = []
        for url in files {
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { failed.append(url) }
        }
        if failed.isEmpty {
            trashMessage = "✓ Moved to Trash. Empty the Trash to finish."
            files = []
        } else {
            trashMessage = "Couldn't move \(failed.count) file\(failed.count == 1 ? "" : "s"). Please delete them in Finder."
            NSWorkspace.shared.activateFileViewerSelecting(failed)
        }
    }
}

// MARK: - Row

private struct ImportRow: View {
    @Binding var row: AuthenticatorImportSheet.Row
    let items: [OtherItem]
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 10 * zoom) {
            Button {
                row.selected.toggle()
            } label: {
                Image(systemName: row.selected ? "checkmark.circle.fill" : "circle")
                    .zFont(.title3)
                    .foregroundStyle(row.selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .buttonStyle(.plain)
            .disabled(row.isSaved)
            .help(row.selected ? "Will be saved in Asterism. Untick if you don't need it." : "Not needed")

            VStack(alignment: .leading, spacing: 1) {
                Text(row.account.displayIssuer).zFont(.body, weight: .medium).lineLimit(1)
                if !row.account.name.isEmpty && !row.account.issuer.isEmpty {
                    Text(row.account.name).zFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6 * zoom) {
                    statusBadge
                    if row.onPhoneTwice { Badge(text: "On phone more than once", color: .purple) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let totp = row.account.totp {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 6 * zoom) {
                        Text(Self.grouped(totp.code(at: context.date)))
                            .zFont(.body, design: .monospaced, monospacedDigit: true)
                            .privacySensitive()
                        Text("\(totp.secondsRemaining(at: context.date))s")
                            .zFont(.caption, monospacedDigit: true).foregroundStyle(.secondary)
                            .zFrame(width: 26, alignment: .trailing)
                    }
                }
            }

            if row.isSaved {
                Text("Nothing to do").zFont(.callout).foregroundStyle(.secondary)
                    .zFrame(width: 230, alignment: .trailing).lineLimit(1)
            } else {
                ZMenuPicker(title: "Save to", selection: $row.target, options: targetOptions, maxTitleWidth: 190)
                    .zFrame(width: 230, alignment: .trailing)
                    .disabled(!row.selected)
            }
        }
        .padding(.horizontal, 12 * zoom)
        .padding(.vertical, 8 * zoom)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9 * zoom, style: .continuous))
        .opacity(row.selected || row.isSaved ? 1 : 0.6)
    }

    private func title(_ id: UUID?) -> String {
        items.first { $0.id == id }?.title ?? "an item"
    }

    @ViewBuilder private var statusBadge: some View {
        switch row.status {
        case .saved(let id): Badge(text: "Saved in “\(title(id))”", color: .green)
        case .missing(let id): Badge(text: "Missing · “\(title(id))” has no 2FA", color: .orange)
        case .noLogin: Badge(text: "Missing · no login in Asterism", color: .gray)
        case .differentCode(let id):
            HStack(spacing: 6 * zoom) {
                Badge(text: "Different code in “\(title(id))”", color: .red)
                if let saved = items.first(where: { $0.id == id }).flatMap({ TOTP($0.totp.value) }) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("Asterism: \(Self.grouped(saved.code(at: context.date)))")
                            .zFont(.caption, design: .monospaced, monospacedDigit: true)
                            .foregroundStyle(.secondary).privacySensitive()
                    }
                }
            }
        }
    }

    private var targetOptions: [(value: OTPImport.Target, title: String)] {
        let suggested = OTPImport.candidates(for: row.account, in: items)
        let rest = items.filter { i in !suggested.contains { $0.id == i.id } }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        func label(_ item: OtherItem) -> String {
            let who = item.username.isEmpty ? "" : " · \(item.username)"
            return "Add to \(item.title)\(who)\(item.totp.value.isEmpty ? "" : " (replaces its 2FA)")"
        }
        return [(OTPImport.Target.newItem, "New item")]
            + (suggested + rest).map { (OTPImport.Target.item($0.id), label($0)) }
    }

    static func grouped(_ code: String) -> String {
        let mid = code.count / 2
        return code.prefix(mid) + " " + code.suffix(code.count - mid)
    }
}

// MARK: - Camera

/// Live camera preview that reports QR codes. The camera runs only while this view is on screen.
struct QRCameraView: NSViewRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> QRScanner { QRScanner() }

    func makeNSView(context: Context) -> NSView {
        let scanner = context.coordinator
        scanner.onCode = onCode
        let view = CameraHostView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        view.message = "Starting camera…"
        scanner.onStatus = { [weak view] text in view?.message = text }
        let preview = AVCaptureVideoPreviewLayer(session: scanner.session)
        preview.videoGravity = .resizeAspectFill
        view.previewLayer = preview
        view.layer?.addSublayer(preview)
        scanner.start()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCode = onCode
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: QRScanner) {
        coordinator.stop()
    }
}

final class CameraHostView: NSView {
    var previewLayer: AVCaptureVideoPreviewLayer?
    private let label = NSTextField(labelWithString: "")
    var message: String? {
        didSet {
            label.stringValue = message ?? ""
            label.isHidden = message == nil
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.textColor = .white
        label.alignment = .center
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.maximumNumberOfLines = 3
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        previewLayer?.frame = bounds
        label.frame = bounds.insetBy(dx: 20, dy: 0).offsetBy(dx: 0, dy: -bounds.height / 2 + 20)
        label.frame.size.height = 40
        label.frame.origin.y = 12
    }
}

final class QRScanner: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var onCode: ((String) -> Void)?
    var onStatus: ((String?) -> Void)?
    private let queue = DispatchQueue(label: "bankvault.qrscanner")
    private var lastScan = Date.distantPast

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if granted { self.configure() } else { self.onStatus?("Camera access is off. Turn it on in System Settings → Privacy & Security → Camera.") }
                }
            }
        default:
            onStatus?("Camera access is off. Turn it on in System Settings → Privacy & Security → Camera.")
        }
    }

    private func configure() {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
                                                         mediaType: .video, position: .unspecified)
        guard let device = AVCaptureDevice.default(for: .video) ?? discovery.devices.first,
              let input = try? AVCaptureDeviceInput(device: device) else {
            onStatus?("No camera found. Choose a screenshot instead.")
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .high
        if session.canAddInput(input) { session.addInput(input) }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        onStatus?("Hold the QR code up to the camera")
        queue.async { self.session.startRunning() }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastScan) > 0.2, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastScan = now
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]).perform([request])
        let codes = (request.results ?? []).compactMap(\.payloadStringValue)
        guard !codes.isEmpty else { return }
        DispatchQueue.main.async { codes.forEach { self.onCode?($0) } }
    }
}
