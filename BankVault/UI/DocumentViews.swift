import AppKit
import CoreImage
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Browser

struct DocumentsBrowser: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var nav: NavigationModel
    @State private var editing: IDDocument?

    var body: some View {
        let order = DocumentKind.allCases
        let docs = store.contents.documents.sorted {
            let a = order.firstIndex(of: $0.kind)!, b = order.firstIndex(of: $1.kind)!
            return a != b ? a < b : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        CollectionBrowser(items: docs, selection: $nav.selectedDocument,
                          emptyTitle: "No Documents", emptyIcon: "person.text.rectangle",
                          searchText: { "\($0.displayName) \($0.kind.title) \($0.holderName) \($0.nickname)" },
                          addTitle: "New Document",
                          onAdd: { editing = IDDocument(kind: .other) }) { doc in
            ItemRow(title: doc.displayName, subtitle: doc.subtitle) {
                IconTile(symbol: doc.kind.icon, color: doc.kind.color, size: 30)
                    .overlay(alignment: .bottomTrailing) {
                        if let status = ExpiryStatus(doc.expiry), status != .valid {
                            Circle().fill(status.color).zFrame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                                .offset(x: 3, y: 3)
                        }
                    }
            }
        } detail: { doc in
            DocumentDetailView(doc: doc, onEdit: { editing = doc }).environment(\.usageTarget, .document(doc.id))
        }
        .sheet(item: $editing) { doc in
            let isNew = !store.contents.documents.contains { $0.id == doc.id }
            DocumentEditorView(original: doc, isNew: isNew) { saved in
                store.upsertDocument(saved)
                nav.open(.document(saved.id), in: store.contents)
            }
        }
    }
}

extension DocumentKind {
    var color: Color { DocumentFace.palette(for: self).first ?? .gray }
}

enum ExpiryStatus {
    case valid, soon, expired

    init?(_ date: Date?, now: Date = Date()) {
        guard let date else { return nil }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: date).day ?? 0
        self = days < 0 ? .expired : days <= 90 ? .soon : .valid
    }

    var color: Color {
        switch self {
        case .valid: return .green
        case .soon: return .orange
        case .expired: return .red
        }
    }
}

// MARK: - Card face

struct DocumentFace: View {
    let doc: IDDocument
    @Environment(\.uiScale) private var zoom

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(doc.cardIssuer)
                        .zFont(.caption2, weight: .semibold)
                        .textCase(.uppercase)
                        .opacity(0.75)
                        .lineLimit(1)
                    Text(doc.displayName).zFont(.headline).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: doc.kind.icon).zFont(.title3).opacity(0.85)
            }
            Spacer(minLength: 6)
            HStack(alignment: .center, spacing: 12 * zoom) {
                if doc.kind.showsPhoto { photo }
                VStack(alignment: .leading, spacing: 3 * zoom) {
                    Text(doc.holderName.isEmpty ? " " : doc.holderName.uppercased())
                        .zFont(.callout, weight: .semibold).lineLimit(2).minimumScaleFactor(0.8)
                    ForEach(faceLines, id: \.self) { line in
                        Text(line).zFont(.caption).opacity(0.85).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 6)
            HStack(alignment: .lastTextBaseline) {
                Text(maskedNumber).zFont(size: 15, weight: .medium, design: .monospaced).lineLimit(1)
                Spacer()
                if let expiry = doc.expiry {
                    Text("VALID TILL \(DocDate.format(expiry))").zFont(.caption2, weight: .semibold, design: .monospaced).opacity(0.85)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(16 * zoom)
        .zFrame(width: 320, height: 200)
        .background(LinearGradient(colors: Self.palette(for: doc.kind), startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14 * zoom, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(doc.displayName), \(doc.holderName)")
    }

    @ViewBuilder private var photo: some View {
        let shape = RoundedRectangle(cornerRadius: 6 * zoom, style: .continuous)
        if let image = doc.image(.photo), let ns = DocImageCache.shared.image(image) {
            Image(nsImage: ns).resizable().scaledToFill()
                .zFrame(width: 54, height: 68).clipShape(shape)
                .overlay(shape.strokeBorder(.white.opacity(0.3)))
        } else {
            Image(systemName: "person.fill").zFont(size: 30).opacity(0.55)
                .zFrame(width: 54, height: 68)
                .background(.white.opacity(0.14), in: shape)
        }
    }

    private var faceLines: [String] {
        var lines: [String] = []
        let dob = doc["dob"]
        let sex = doc["sex"]
        if !dob.isEmpty || !sex.isEmpty {
            lines.append([dob.isEmpty ? "" : "DOB \(dob)", sex].filter { !$0.isEmpty }.joined(separator: "  ·  "))
        }
        switch doc.kind {
        case .studentID where !doc["program"].isEmpty: lines.append(doc["program"])
        case .drivingLicence where !doc["vehicleClasses"].isEmpty: lines.append(doc["vehicleClasses"].replacingOccurrences(of: ",", with: " · "))
        case .vehicleRC where !doc["makeModel"].isEmpty: lines.append(doc["makeModel"])
        case .insurance:
            if !doc["cover"].isEmpty { lines.append("Cover ₹\(doc["cover"])") }
            if let due = DocDate.parse(doc[DocKeys.premiumDue]) { lines.append("Premium due \(DocDate.format(due))") }
        case .investment:
            if !doc["amount"].isEmpty { lines.append("₹\(doc["amount"])") }
            if !doc["nominee"].isEmpty { lines.append("Nominee \(doc["nominee"])") }
        default: break
        }
        if !doc["bloodGroup"].isEmpty && lines.count < 3 { lines.append("Blood \(doc["bloodGroup"])") }
        return lines
    }

    private var maskedNumber: String {
        guard !doc.number.isEmpty else { return doc.kind.numberLabel.uppercased() }
        return doc.kind == .aadhaar ? "•••• •••• \(doc.lastFour)" : "••••••\(doc.lastFour)"
    }

    static func palette(for kind: DocumentKind) -> [Color] {
        func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        switch kind {
        case .aadhaar: return [c(0.90, 0.42, 0.12), c(0.62, 0.20, 0.10)]
        case .pan: return [c(0.12, 0.38, 0.70), c(0.30, 0.60, 0.88)]
        case .passport: return [c(0.10, 0.16, 0.42), c(0.24, 0.30, 0.62)]
        case .drivingLicence: return [c(0.06, 0.45, 0.48), c(0.22, 0.66, 0.62)]
        case .voterID: return [c(0.38, 0.34, 0.34), c(0.58, 0.53, 0.50)]
        case .studentID: return [c(0.55, 0.16, 0.24), c(0.82, 0.34, 0.40)]
        case .vehicleRC: return [c(0.20, 0.42, 0.20), c(0.42, 0.64, 0.30)]
        case .insurance: return [c(0.70, 0.14, 0.26), c(0.90, 0.36, 0.40)]
        case .investment: return [c(0.08, 0.40, 0.34), c(0.16, 0.62, 0.48)]
        case .other: return [c(0.40, 0.28, 0.65), c(0.62, 0.46, 0.86)]
        }
    }
}

// MARK: - Detail

struct DocumentDetailView: View {
    @EnvironmentObject private var store: VaultStore
    let doc: IDDocument
    let onEdit: () -> Void
    @State private var confirmDelete = false
    @State private var viewing: DocImage?
    @Environment(\.uiScale) private var zoom

    var body: some View {
        VStack(spacing: 0) {
            DetailActionBar(quick: QuickCopy.list(
                QuickCopy(doc.kind.numberCopyLabel,
                          icon: "number", risk: .standard, value: doc.number),
                QuickCopy("Name", icon: "person", value: doc.holderName),
                QuickCopy("DOB", icon: "gift", value: doc["dob"]),
                QuickCopy("Address", icon: "house", value: doc["address"])
            ), onEdit: onEdit, menu: [
                MenuAction(title: "Delete Document…", icon: "trash", destructive: true) { confirmDelete = true },
            ])
            Form {
                Section {
                    DetailHero(title: doc.displayName,
                               subtitle: doc.nickname.isEmpty ? "" : doc.kind.title,
                               updatedAt: doc.updatedAt) {
                        DocumentFace(doc: doc).padding(.bottom, 6)
                    }
                }

                Section {
                    if !doc.number.isEmpty {
                        SecretRow(label: doc.kind.numberLabel, secret: SecretValue(doc.number), icon: "number",
                                  style: doc.kind == .aadhaar ? .cardNumber : .tail)
                    }
                    ForEach(doc.kind.fields.filter { $0.key != "title" && !(DocKeys.validity.contains($0.key) && DocDate.parse(doc[$0.key]) != nil) }) { field in
                        DocFieldRow(doc: doc, field: field)
                    }
                    if !hasAnyDetail {
                        Text("No details yet. Click Edit to add them.").foregroundStyle(.secondary)
                    }
                } header: {
                    SectionHeader(title: "Details", icon: "info.circle")
                }

                if !doc.validities.isEmpty {
                    Section {
                        ForEach(doc.validities, id: \.label) { v in
                            ValidityRow(label: v.label, date: v.date)
                        }
                    } header: {
                        SectionHeader(title: "Validity", icon: "calendar.badge.clock")
                    }
                }

                if !shownImages.isEmpty || !doc.qrText.isEmpty {
                    Section {
                        if !doc.qrText.isEmpty {
                            QRDataRow(text: doc.qrText)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150 * zoom, maximum: 220 * zoom), spacing: 12 * zoom, alignment: .top)],
                                  alignment: .leading, spacing: 12 * zoom) {
                            ForEach(shownImages) { image in
                                DocImageTile(image: image) { viewing = image }
                            }
                        }
                        .padding(.vertical, 4 * zoom)
                    } header: {
                        SectionHeader(title: "Images", icon: "photo.on.rectangle")
                    }
                }

                if !doc.customFields.isEmpty {
                    Section {
                        ForEach(doc.customFields) { CustomFieldRow(field: $0) }
                    } header: {
                        SectionHeader(title: "Custom Fields", icon: "list.bullet.rectangle")
                    }
                }

                if !doc.notes.isEmpty {
                    Section {
                        Text(doc.notes).textSelection(.enabled).foregroundStyle(.secondary)
                    } header: {
                        SectionHeader(title: "Notes", icon: "note.text")
                    }
                }
            }
            .formStyle(.panel)
        }
        .sheet(item: $viewing) { image in
            DocImageViewer(doc: doc, image: image)
        }
        .confirmationDialog("Delete \(doc.displayName)?", isPresented: $confirmDelete) {
            Button("Delete Document", role: .destructive) { store.deleteDocument(doc.id) }
        } message: {
            Text("Its images are deleted too. Older encrypted backups still contain this document.")
        }
    }

    /// Stored images in slot order; the QR is redrawn from its text when no picture of it was saved.
    private var shownImages: [DocImage] {
        doc.kind.imageSlots.compactMap { slot in
            if let image = doc.image(slot) { return image }
            if slot == .qr, !doc.qrText.isEmpty { return DocImageIO.qrImage(for: doc.qrText) }
            return nil
        }
    }

    private var hasAnyDetail: Bool {
        !doc.number.isEmpty || doc.kind.fields.contains { !doc[$0.key].isEmpty }
    }
}

/// One schema field on the detail page. Empty fields are hidden.
struct DocFieldRow: View {
    let doc: IDDocument
    let field: DocField
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        let value = doc[field.key]
        switch field.type {
        case .text(let mono):
            FieldRow(label: field.label, value: value, icon: field.icon, monospaced: mono)
        case .date:
            if !value.isEmpty {
                LabeledContent {
                    HStack(spacing: 6) {
                        if field.key == "dob", let d = DocDate.parse(value), let age = DocDate.age(from: d) {
                            Text("\(age) yrs").zFont(.caption).foregroundStyle(.tertiary)
                        }
                        Text(value).zFont(.body, monospacedDigit: true).textSelection(.enabled)
                        CopyButton(sensitive: false, field: field.label) { value }.opacity(hovering ? 1 : 0)
                    }
                } label: {
                    RowLabel(title: field.label, icon: field.icon)
                }
                .onHover { hovering = $0 }
            }
        case .multiline:
            if !value.isEmpty {
                VStack(alignment: .leading, spacing: 6 * zoom) {
                    HStack {
                        RowLabel(title: field.label, icon: field.icon)
                        Spacer()
                        CopyButton(sensitive: false, field: field.label) { value }.opacity(hovering ? 1 : 0)
                    }
                    Text(value).textSelection(.enabled).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 26 * zoom)
                }
                .onHover { hovering = $0 }
            }
        case .choice:
            FieldRow(label: field.label, value: value, icon: field.icon, copyable: false)
        case .multiChoice:
            if !value.isEmpty {
                LabeledContent {
                    FlowLayout(spacing: 6 * zoom, alignment: .trailing) {
                        ForEach(value.split(separator: ",").map(String.init), id: \.self) { tag in
                            Text(tag)
                                .zFont(.caption, weight: .semibold, design: .monospaced)
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 8 * zoom).padding(.vertical, 3 * zoom)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                    }
                } label: {
                    RowLabel(title: field.label, icon: field.icon)
                }
            }
        case .toggle:
            if !value.isEmpty {
                LabeledContent {
                    Label("Yes", systemImage: "checkmark.circle.fill").labelStyle(TightLabelStyle())
                        .foregroundStyle(.green)
                } label: {
                    RowLabel(title: field.label, icon: field.icon)
                }
            }
        case .relation(let options):
            FieldRow(label: relationLabel(options), value: value, icon: field.icon)
        }
    }

    private func relationLabel(_ options: [String]) -> String {
        let t = doc[field.key + ".type"]
        return t.isEmpty ? (options.first ?? field.label) : t
    }
}

struct ValidityRow: View {
    let label: String
    let date: Date

    var body: some View {
        let status = ExpiryStatus(date) ?? .valid
        LabeledContent {
            HStack(spacing: 8) {
                Text(DocDate.format(date)).zFont(.body, monospacedDigit: true)
                Text(status == .expired ? "Expired \(DocDate.relative(date))" : DocDate.relative(date).capitalizedFirst)
                    .zFont(.caption, weight: .semibold)
                    .foregroundStyle(status.color)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(status.color.opacity(0.14), in: Capsule())
            }
        } label: {
            RowLabel(title: label, icon: status == .valid ? "checkmark.seal" : "exclamationmark.triangle")
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Images

/// Decoded images keyed by id, so scrolling and re-rendering don't decode JPEGs again. Emptied on lock.
@MainActor
final class DocImageCache {
    static let shared = DocImageCache()
    private let cache = NSCache<NSUUID, NSImage>()

    func image(_ image: DocImage) -> NSImage? {
        if let hit = cache.object(forKey: image.id as NSUUID) { return hit }
        guard let decoded = NSImage(data: image.data) else { return nil }
        cache.setObject(decoded, forKey: image.id as NSUUID)
        return decoded
    }

    func removeAll() { cache.removeAllObjects() }
}

enum DocImageIO {
    /// Downscales and re-encodes an imported picture. QR codes and signatures stay lossless.
    static func encode(_ image: NSImage, slot: DocImageSlot) -> Data? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let maxSide: CGFloat = slot.lossless ? 1400 : 2200
        let w = CGFloat(source.width), h = CGFloat(source.height)
        let scale = min(1, maxSide / max(w, h))
        let size = CGSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if !slot.lossless {
            ctx.setFillColor(.white)
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        ctx.interpolationQuality = slot == .qr ? .none : .high
        ctx.draw(source, in: CGRect(origin: .zero, size: size))
        guard let scaled = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: scaled)
        return slot.lossless ? rep.representation(using: .png, properties: [:])
            : rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    /// Redraws a QR code from its text, as a crisp PNG. Cached by content.
    @MainActor
    static func qrImage(for text: String) -> DocImage? {
        let digest = SHA256.hash(data: Data(text.utf8))
        let bytes = Array(digest.prefix(16))
        let id = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                             bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        if let cached = qrMemo[text] { return cached }
        guard let png = qrPNG(text) else { return nil }
        let image = DocImage(id: id, slot: .qr, data: png)
        qrMemo = [text: image]   // only the latest one is kept
        return image
    }

    @MainActor private static var qrMemo: [String: DocImage] = [:]

    static func qrPNG(_ text: String) -> Data? {
        let message = Data(text.utf8)
        for level in ["M", "L"] {
            guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
            filter.setValue(message, forKey: "inputMessage")
            filter.setValue(level, forKey: "inputCorrectionLevel")
            guard let output = filter.outputImage, output.extent.width > 0 else { continue }
            let scale = max(1, (1200 / output.extent.width).rounded(.down))
            let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .composited(over: CIImage(color: .white).cropped(to: output.extent.applying(CGAffineTransform(scaleX: scale, y: scale))))
            let padded = scaled.composited(over: CIImage(color: .white).cropped(to: scaled.extent.insetBy(dx: -scale * 4, dy: -scale * 4)))
            guard let cg = CIContext().createCGImage(padded, from: padded.extent) else { continue }
            return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        }
        return nil
    }

    static func isPNG(_ data: Data) -> Bool { data.starts(with: [0x89, 0x50, 0x4E, 0x47]) }

    @MainActor
    static func chooseFile() -> NSImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a scan, photo or screenshot"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return NSImage(contentsOf: url)
    }

    static func pasteboardImage() -> NSImage? {
        NSImage(pasteboard: .general)
    }

    static func canPaste() -> Bool {
        NSImage.canInit(with: .general)
    }

    /// Text inside a QR code, if the picture contains one.
    static func qrText(_ data: Data) -> String? {
        guard let ci = CIImage(data: data),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return nil }
        return detector.features(in: ci).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }

    @MainActor
    static func save(_ image: DocImage, name: String) {
        let png = isPNG(image.data)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [png ? .png : .jpeg]
        panel.nameFieldStringValue = "\(name).\(png ? "png" : "jpg")"
        panel.message = "This copy is not encrypted. Delete it when you're done."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try image.data.write(to: url, options: .atomic)
            ToastCenter.shared.show("Saved \(url.lastPathComponent)", icon: "square.and.arrow.down.fill")
        } catch {
            ToastCenter.shared.show("Couldn't save: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill")
        }
    }
}

struct DocImageTile: View {
    @Environment(\.themeAccent) private var accent
    let image: DocImage
    let action: () -> Void
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6 * zoom) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous)
                        .fill(image.slot.lossless ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.primary.opacity(0.05)))
                    if let ns = DocImageCache.shared.image(image) {
                        Image(nsImage: ns).resizable().interpolation(image.slot == .qr ? .none : .high)
                            .scaledToFit()
                            .padding(image.slot.lossless ? 10 * zoom : 0)
                    }
                }
                .frame(height: 110 * zoom)
                .clipShape(RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous)
                        .strokeBorder(hovering ? accent.opacity(0.6) : Color.panelStroke, lineWidth: hovering ? 1.5 : 1)
                }
                Label(image.slot.title, systemImage: image.slot.icon)
                    .labelStyle(TightLabelStyle())
                    .zFont(.callout, weight: .medium)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open \(image.slot.title)")
    }
}

struct DocImageViewer: View {
    let doc: IDDocument
    let image: DocImage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    @State private var qrText: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10 * zoom) {
                IconTile(symbol: image.slot.icon, color: doc.kind.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(image.slot.title).zFont(.headline)
                    Text(doc.displayName).zFont(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 24 * zoom)
            .padding(.top, 18 * zoom)
            .padding(.bottom, 12 * zoom)

            ZStack {
                if image.slot.lossless { Color.white }
                if let ns = DocImageCache.shared.image(image) {
                    Image(nsImage: ns).resizable().interpolation(image.slot == .qr ? .none : .high)
                        .scaledToFit()
                        .padding(image.slot.lossless ? 24 * zoom : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12 * zoom, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12 * zoom, style: .continuous).strokeBorder(Color.panelStroke))
            .padding(.horizontal, 24 * zoom)

            if let qrText {
                HStack(spacing: 8 * zoom) {
                    Image(systemName: "qrcode.viewfinder").foregroundStyle(.secondary)
                    Text(qrText).zFont(.caption, design: .monospaced).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button {
                        ClipboardGuard.shared.copy(qrText, sensitive: true)
                        ToastCenter.shared.copied("QR text", sensitive: true)
                    } label: {
                        Label("Copy QR Text", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.zCompact)
                }
                .padding(.horizontal, 24 * zoom)
                .padding(.top, 10 * zoom)
            }

            HStack(spacing: 8 * zoom) {
                Button {
                    ClipboardGuard.shared.copyImage(image.data, png: DocImageIO.isPNG(image.data))
                    ToastCenter.shared.copied("Image", sensitive: true)
                } label: {
                    Label("Copy Image", systemImage: "doc.on.doc")
                }
                .buttonStyle(.zBordered)
                .keyboardShortcut("c", modifiers: .command)
                Button {
                    DocImageIO.save(image, name: "\(doc.displayName) – \(image.slot.title)")
                } label: {
                    Label("Save…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.zBordered)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.zProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24 * zoom)
            .padding(.vertical, 14 * zoom)
        }
        .overlay(alignment: .bottom) { ToastOverlay().padding(.bottom, 50 * zoom) }
        .zSheetFrame(minWidth: 520, idealWidth: 720, minHeight: 480, idealHeight: 640)
        .task(id: image.id) {
            if image.slot == .qr, !doc.qrText.isEmpty { qrText = doc.qrText; return }
            guard image.slot == .qr || image.slot == .back || image.slot == .front else { return }
            let data = image.data
            qrText = await Task.detached(priority: .userInitiated) { DocImageIO.qrText(data) }.value
        }
    }
}

// MARK: - Editor

struct DocumentEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.uiScale) private var zoom
    let original: IDDocument
    let isNew: Bool
    let onSave: (IDDocument) -> Void
    @State private var draft: IDDocument
    @State private var chosen: Bool
    @State private var showMore: Bool

    init(original: IDDocument, isNew: Bool, onSave: @escaping (IDDocument) -> Void) {
        self.original = original
        self.isNew = isNew
        self.onSave = onSave
        _draft = State(initialValue: original)
        _chosen = State(initialValue: !isNew)
        _showMore = State(initialValue: !original.customFields.isEmpty)
    }

    var body: some View {
        EditorSheet(title: !chosen ? "New Document" : isNew ? "New \(draft.kind.title)" : "Edit \(original.displayName)",
                    canSave: chosen, onCancel: { dismiss() }, onSave: save) {
            IconTile(symbol: chosen ? draft.kind.icon : "person.text.rectangle.fill",
                     color: chosen ? draft.kind.color : .gray)
        } content: {
            if !chosen {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150 * zoom), spacing: 10 * zoom)], spacing: 10 * zoom) {
                        ForEach(DocumentKind.allCases) { kind in
                            KindTile(kind: kind) {
                                withAnimation(.snappy(duration: 0.25)) {
                                    draft.kind = kind
                                    chosen = true
                                }
                            }
                        }
                    }
                } header: {
                    SectionHeader(title: "What kind of document?", icon: "square.grid.2x2")
                }
                .containerValue(\.panelPlain, true)
            } else {
                form
            }
        }
        .zSheetFrame(minWidth: 580, idealWidth: 660, minHeight: 560, idealHeight: 720)
        .onChange(of: draft.images) { _, images in
            // A picture of the QR: read its text too, so it can be redrawn and (for Aadhaar) fill the form.
            guard draft.qrText.isEmpty, let qr = images.first(where: { $0.slot == .qr }) else { return }
            let data = qr.data
            Task {
                let text = await Task.detached(priority: .userInitiated) { DocImageIO.qrText(data) }.value
                if let text, draft.qrText.isEmpty { draft.qrText = text }
            }
        }
    }

    @ViewBuilder private var form: some View {
        Section {
            PickerRow(title: "Type", icon: "doc.text", selection: $draft.kind,
                      options: DocumentKind.allCases.map { ($0, $0.title) })
            IconField(title: "Label", icon: "tag", text: $draft.nickname, prompt: "Optional, e.g. Mom's \(draft.kind.shortTitle)")
            DocNumberInput(kind: draft.kind, number: $draft.number)
        }

        Section {
            ForEach(draft.kind.fields) { field in
                DocFieldInput(field: field, doc: $draft)
            }
        } header: {
            SectionHeader(title: "Details", icon: "info.circle")
        } footer: {
            Text("Dates are typed as DD/MM/YYYY. Slashes are added for you.")
        }

        Section {
            ForEach(draft.kind.imageSlots) { slot in
                DocImageInput(slot: slot, images: $draft.images,
                              preview: slot == .qr && draft.image(.qr) == nil && !draft.qrText.isEmpty
                                ? DocImageIO.qrImage(for: draft.qrText) : nil)
                if slot == .qr {
                    QRDataInput(doc: $draft)
                }
            }
        } header: {
            SectionHeader(title: "Images", icon: "photo.on.rectangle")
        } footer: {
            Text("For the QR, you can paste the text a scanner app shows instead of a picture; Asterism redraws the code from it. Pictures can be chosen, pasted or dragged onto their row. Everything is stored encrypted inside the vault.")
        }

        Section {
            IconField(title: "Notes", icon: "note.text", text: $draft.notes, multiline: true)
            Button {
                withAnimation(.snappy) { showMore.toggle() }
            } label: {
                HStack {
                    RowLabel(title: "Custom Fields", icon: "list.bullet.rectangle")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .zFont(.caption, weight: .semibold)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showMore ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        if showMore {
            CustomFieldsEditor(fields: $draft.customFields)
        }
    }

    private func save() {
        var doc = draft
        doc.nickname = doc.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        doc.number = doc.kind.normalize(doc.number)
        // Drop values that belong to another document type (left over after switching type).
        var keep = Set(doc.kind.fields.map(\.key))
        for f in doc.kind.fields { if case .relation = f.type { keep.insert(f.key + ".type") } }
        doc.fields = doc.fields
            .filter { keep.contains($0.key) }
            .mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.value.isEmpty }
        doc.images.removeAll { !doc.kind.imageSlots.contains($0.slot) }
        doc.qrText = doc.qrText.trimmingCharacters(in: .whitespacesAndNewlines)
        doc.customFields.carryHistory(from: original.customFields)
        doc.updatedAt = Date()
        onSave(doc)
        dismiss()
    }
}

private struct KindTile: View {
    let kind: DocumentKind
    let action: () -> Void
    @Environment(\.uiScale) private var zoom
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10 * zoom) {
                IconTile(symbol: kind.icon, color: kind.color, size: 30)
                Text(kind.title).zFont(.body, weight: .medium).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(12 * zoom)
            .background(Color.panelFill, in: RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10 * zoom, style: .continuous)
                    .strokeBorder(hovering ? kind.color.opacity(0.7) : Color.panelStroke, lineWidth: hovering ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

struct DocNumberInput: View {
    let kind: DocumentKind
    @Binding var number: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            LabeledContent {
                TextField(kind.numberLabel, text: $number, prompt: Text(kind.numberPrompt))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .zFont(.body, design: .monospaced)
                    .foregroundStyle(.primary)
            } label: {
                RowLabel(title: kind.numberLabel, icon: "number")
            }
            if let warning = kind.numberWarning(number) {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(TightLabelStyle())
                    .zFont(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

/// Editor control for one schema field.
struct DocFieldInput: View {
    let field: DocField
    @Binding var doc: IDDocument

    var body: some View {
        let value = Binding(get: { doc[field.key] }, set: { doc[field.key] = $0 })
        switch field.type {
        case .text:
            IconField(title: field.label, icon: field.icon, text: value, prompt: field.prompt)
        case .date:
            DocDateInput(title: field.label, icon: field.icon, text: value)
        case .multiline:
            IconField(title: field.label, icon: field.icon, text: value, multiline: true)
        case .choice(let options):
            LabeledContent {
                ChipPicker(options: options, selected: value.wrappedValue.isEmpty ? [] : [value.wrappedValue]) { option in
                    value.wrappedValue = value.wrappedValue == option ? "" : option
                }
            } label: {
                RowLabel(title: field.label, icon: field.icon)
            }
        case .multiChoice(let options):
            let selected = value.wrappedValue.split(separator: ",").map(String.init)
            LabeledContent {
                ChipPicker(options: options, selected: Set(selected)) { option in
                    var next = selected
                    if let i = next.firstIndex(of: option) { next.remove(at: i) } else { next.append(option) }
                    value.wrappedValue = options.filter(next.contains).joined(separator: ",")
                }
            } label: {
                RowLabel(title: field.label, icon: field.icon)
            }
        case .toggle:
            Toggle(isOn: Binding(get: { !value.wrappedValue.isEmpty }, set: { value.wrappedValue = $0 ? "Yes" : "" })) {
                RowLabel(title: field.label, icon: field.icon)
            }
        case .relation(let options):
            let typeKey = field.key + ".type"
            let current = doc[typeKey].isEmpty ? options[0] : doc[typeKey]
            LabeledContent {
                ChipPicker(options: options, selected: [current]) { doc[typeKey] = $0 }
            } label: {
                RowLabel(title: field.label, icon: field.icon)
            }
            IconField(title: current, icon: "person", text: value, prompt: "Name")
        }
    }
}

/// Single- or multi-select chips. Used instead of menus: every option is one click away.
struct ChipPicker: View {
    @Environment(\.themeAccent) private var accent
    let options: [String]
    let selected: Set<String>
    let toggle: (String) -> Void
    @Environment(\.uiScale) private var zoom

    var body: some View {
        FlowLayout(spacing: 6 * zoom, alignment: .trailing) {
            ForEach(options, id: \.self) { option in
                let on = selected.contains(option)
                Button {
                    withAnimation(.snappy(duration: 0.15)) { toggle(option) }
                } label: {
                    Text(option)
                        .zFont(.callout, weight: on ? .semibold : .regular)
                        .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .padding(.horizontal, 10 * zoom)
                        .padding(.vertical, 4 * zoom)
                        .background {
                            Capsule().fill(on ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.primary.opacity(0.07)))
                        }
                        .overlay { if !on { Capsule().strokeBorder(Color.panelStroke) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct DocDateInput: View {
    let title: String
    let icon: String
    @Binding var text: String

    var body: some View {
        let invalid = text.count == 10 && DocDate.parse(text) == nil
        LabeledContent {
            HStack(spacing: 6) {
                if invalid {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Not a real date")
                }
                TextField(title, text: Binding(get: { text }, set: { text = DocDate.mask($0) }), prompt: Text("DD/MM/YYYY"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .zFont(.body, monospacedDigit: true)
                    .foregroundStyle(.primary)
                    .zFrame(width: 120)
            }
        } label: {
            RowLabel(title: title, icon: icon)
        }
    }
}

struct DocImageInput: View {
    @Environment(\.themeAccent) private var accent
    let slot: DocImageSlot
    @Binding var images: [DocImage]
    /// Shown when there's no stored picture, e.g. a QR redrawn from its text.
    var preview: DocImage?
    @Environment(\.uiScale) private var zoom
    @State private var targeted = false
    @State private var error: String?

    var body: some View {
        let current = images.first { $0.slot == slot }
        LabeledContent {
            HStack(spacing: 8 * zoom) {
                if let error { Text(error).zFont(.caption).foregroundStyle(.orange) }
                if let shown = current ?? preview, let ns = DocImageCache.shared.image(shown) {
                    Image(nsImage: ns).resizable().interpolation(slot == .qr ? .none : .high).scaledToFit()
                        .zFrame(width: 54, height: 36)
                        .background(slot.lossless ? Color.white : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 5 * zoom, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5 * zoom, style: .continuous).strokeBorder(Color.panelStroke))
                }
                Button(current == nil ? "Choose…" : "Replace…") {
                    if let image = DocImageIO.chooseFile() { set(image) }
                }
                .buttonStyle(.zCompact)
                Button("Paste") {
                    if let image = DocImageIO.pasteboardImage() { set(image) } else { error = "No picture on the clipboard" }
                }
                .buttonStyle(.zCompact)
                if current != nil {
                    Button {
                        images.removeAll { $0.slot == slot }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.zCompact)
                    .help("Remove \(slot.title)")
                }
            }
        } label: {
            RowLabel(title: slot.title, icon: slot.icon)
        }
        .padding(.vertical, -2 * zoom)
        .background {
            if targeted {
                RoundedRectangle(cornerRadius: 8 * zoom, style: .continuous)
                    .strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .padding(-6 * zoom)
            }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: $targeted) { providers in
            guard let provider = providers.first else { return false }
            if provider.canLoadObject(ofClass: NSImage.self) {
                _ = provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage else { return }
                    DispatchQueue.main.async { set(image) }
                }
                return true
            }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, let image = NSImage(contentsOf: url) else { return }
                DispatchQueue.main.async { set(image) }
            }
            return true
        }
    }

    private func set(_ image: NSImage) {
        guard let data = DocImageIO.encode(image, slot: slot) else {
            error = "Couldn't read that picture"
            return
        }
        error = nil
        images.removeAll { $0.slot == slot }
        images.append(DocImage(slot: slot, data: data))
    }
}

// MARK: - Flow layout

/// Wraps its children onto new lines, like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var alignment: HorizontalAlignment = .leading

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = alignment == .trailing ? bounds.maxX - row.width : bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width && !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}


// MARK: - QR text

/// "QR Data · 1,842 characters" with a copy button, on the detail page.
struct QRDataRow: View {
    let text: String
    @State private var hovering = false

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                Text("\(text.count.formatted()) characters").zFont(.body, monospacedDigit: true)
                CopyButton(sensitive: true) { text }.opacity(hovering ? 1 : 0)
            }
        } label: {
            RowLabel(title: "QR Data", icon: "qrcode.viewfinder")
        }
        .onHover { hovering = $0 }
    }
}

/// Paste the scanned text of the document's QR; Aadhaar QR codes can also fill the form.
struct QRDataInput: View {
    @Binding var doc: IDDocument
    @Environment(\.uiScale) private var zoom
    @State private var filled: String?

    var body: some View {
        let text = doc.qrText.trimmingCharacters(in: .whitespacesAndNewlines)
        let aadhaar = doc.kind == .aadhaar ? AadhaarQR.parse(text) : nil
        VStack(alignment: .leading, spacing: 8 * zoom) {
            HStack {
                RowLabel(title: "QR Data", icon: "qrcode.viewfinder")
                Spacer()
                if !text.isEmpty {
                    Text("\(text.count.formatted()) characters").zFont(.caption, monospacedDigit: true).foregroundStyle(.secondary)
                }
                Button("Paste") {
                    if let s = NSPasteboard.general.string(forType: .string) { doc.qrText = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .buttonStyle(.zCompact)
                if !text.isEmpty {
                    Button { doc.qrText = ""; filled = nil } label: { Image(systemName: "trash") }
                        .buttonStyle(.zCompact)
                        .help("Remove QR data")
                }
            }
            TextField("QR Data", text: $doc.qrText, prompt: Text("Paste the text a scanner app shows for this QR"), axis: .vertical)
                .labelsHidden()
                .lineLimit(1...4)
                .zFont(.caption, design: .monospaced)
                .foregroundStyle(.primary)
                .autocorrectionDisabled()
            if !text.isEmpty && DocImageIO.qrImage(for: text) == nil {
                Label("Too long to redraw as a QR. Add a picture of the QR as well.", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(TightLabelStyle()).zFont(.caption).foregroundStyle(.orange)
            }
            if let aadhaar {
                HStack(spacing: 8 * zoom) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text(filled ?? "Aadhaar QR recognised: \(summary(aadhaar)).")
                        .zFont(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if filled == nil {
                        Button("Fill Details") { fill(from: aadhaar) }.buttonStyle(.zCompact)
                    }
                }
                if !aadhaar.lastFour.isEmpty, doc.number.filter(\.isNumber).count == 12,
                   !doc.number.filter(\.isNumber).hasSuffix(aadhaar.lastFour) {
                    Label("This QR belongs to an Aadhaar ending \(aadhaar.lastFour), not the number above.", systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(TightLabelStyle()).zFont(.caption).foregroundStyle(.orange)
                }
            } else if doc.kind == .aadhaar, text.count > 100, text.allSatisfy(\.isNumber) {
                Label("Looks like an Aadhaar Secure QR, but it couldn't be read. Check that the whole number was pasted.",
                      systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(TightLabelStyle()).zFont(.caption).foregroundStyle(.orange)
            }
        }
        .onChange(of: doc.qrText) { _, _ in filled = nil }
    }

    private func summary(_ qr: AadhaarQR) -> String {
        [qr.name.isEmpty ? nil : "name", qr.dob.isEmpty ? nil : "date of birth", qr.sex.isEmpty ? nil : "sex",
         qr.address.isEmpty ? nil : "address", qr.fullNumber.isEmpty ? nil : "number", qr.photo == nil ? nil : "photo"]
            .compactMap { $0 }.formatted(.list(type: .and))
    }

    /// Fills only empty fields, so nothing typed by hand is overwritten.
    private func fill(from qr: AadhaarQR) {
        var n = 0
        func set(_ key: String, _ value: String) {
            guard !value.isEmpty, doc[key].isEmpty else { return }
            doc[key] = value
            n += 1
        }
        set("name", qr.name)
        set("dob", qr.dob)
        set("sex", qr.sex)
        set("address", qr.address)
        if doc.number.isEmpty, !qr.fullNumber.isEmpty { doc.number = qr.fullNumber; n += 1 }
        if doc.image(.photo) == nil, let photo = qr.photo, let image = NSImage(data: photo),
           let data = DocImageIO.encode(image, slot: .photo) {
            doc.images.append(DocImage(slot: .photo, data: data))
            n += 1
        }
        filled = n == 0 ? "Everything from the QR is already filled in." : "Filled \(n) detail\(n == 1 ? "" : "s") from the QR. Check them before saving."
    }
}
