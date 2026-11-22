import Foundation

/// A labelled email address or phone number ("Personal", "Work"…).
struct ContactEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var label = ""
    var value = ""
}

/// The owner's personal details, for quick copying. ID numbers aren't stored here: they're read live
/// from the matching documents, so each number exists in one place only.
struct Profile: Codable, Hashable {
    static let emailLabels = ["Personal", "Work", "College", "Other"]
    static let phoneLabels = ["Mobile", "Work", "Home", "WhatsApp", "Other"]
    /// Documents whose numbers appear on the profile, in display order.
    static let idKinds: [DocumentKind] = [.aadhaar, .pan, .passport, .drivingLicence, .voterID, .studentID]

    var name = ""
    var photo: DocImage?
    var dob = ""                // DD/MM/YYYY
    var sex = ""
    var bloodGroup = ""
    var emails: [ContactEntry] = []
    var phones: [ContactEntry] = []
    var fatherName = ""
    var motherName = ""
    var nationality = ""
    var address = ""
    var notes = ""
    var customFields: [CustomField] = []
    /// Social profiles and research IDs (Instagram, LinkedIn, ORCID, Google Scholar…).
    var links: [ProfileLink] = []
    var updatedAt: Date?

    init() {}

    var isEmpty: Bool {
        name.isEmpty && photo == nil && dob.isEmpty && emails.isEmpty && phones.isEmpty && address.isEmpty
    }

    var age: Int? { DocDate.parse(dob).flatMap { DocDate.age(from: $0) } }
    var primaryEmail: String { emails.first { !$0.value.isEmpty }?.value ?? "" }
    var primaryPhone: String { phones.first { !$0.value.isEmpty }?.value ?? "" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(.name, default: "")
        photo = try c.decodeIfPresent(DocImage.self, forKey: .photo)
        dob = try c.decode(.dob, default: "")
        sex = try c.decode(.sex, default: "")
        bloodGroup = try c.decode(.bloodGroup, default: "")
        emails = try c.decode(.emails, default: [])
        phones = try c.decode(.phones, default: [])
        fatherName = try c.decode(.fatherName, default: "")
        motherName = try c.decode(.motherName, default: "")
        nationality = try c.decode(.nationality, default: "")
        address = try c.decode(.address, default: "")
        notes = try c.decode(.notes, default: "")
        customFields = try c.decode(.customFields, default: [])
        links = try c.decode(.links, default: [])
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

extension VaultContents {
    /// The owner's document of a kind: one in the profile name, else one without a label such as
    /// "Mom's Aadhaar", else the only one there is.
    func profileDocument(_ kind: DocumentKind) -> IDDocument? {
        let docs = documents.filter { $0.kind == kind && !$0.number.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
        guard !docs.isEmpty else { return nil }
        let name = profile.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, let match = docs.first(where: { $0.holderName.caseInsensitiveCompare(name) == .orderedSame }) {
            return match
        }
        if let unlabelled = docs.first(where: { $0.nickname.isEmpty }) { return unlabelled }
        return docs.count == 1 ? docs[0] : nil
    }

    /// Fills empty profile fields from the owner's documents (Aadhaar first, then licence, PAN, passport…).
    func profileFilledFromDocuments() -> (Profile, Int) {
        var p = profile
        var n = 0
        func take(_ current: inout String, _ value: String) {
            guard current.isEmpty, !value.isEmpty else { return }
            current = value
            n += 1
        }
        let docs = [DocumentKind.aadhaar, .drivingLicence, .pan, .passport, .studentID, .voterID]
            .compactMap { profileDocument($0) }
        for d in docs {
            take(&p.name, d.holderName)
            take(&p.dob, d["dob"])
            take(&p.sex, d["sex"])
            take(&p.bloodGroup, d["bloodGroup"])
            take(&p.fatherName, d["fatherName"])
            take(&p.motherName, d["motherName"])
            take(&p.address, d["address"])
            if p.photo == nil, let photo = d.image(.photo) {
                p.photo = DocImage(slot: .photo, data: photo.data)
                n += 1
            }
            if p.phones.isEmpty, !d["mobile"].isEmpty {
                p.phones = [ContactEntry(label: "Mobile", value: d["mobile"])]
                n += 1
            }
        }
        return (p, n)
    }
}

// MARK: - Social & research links

enum ProfileLinkKind: String, Codable, CaseIterable, Identifiable {
    case instagram, x, linkedin, github, facebook, youtube, website
    case orcid, googleScholar, dblp, researchGate, semanticScholar, openReview
    case other

    var id: String { rawValue }
    enum Group: String, CaseIterable { case social = "Social", research = "Research", other = "Other" }

    var group: Group {
        switch self {
        case .instagram, .x, .linkedin, .github, .facebook, .youtube, .website: return .social
        case .orcid, .googleScholar, .dblp, .researchGate, .semanticScholar, .openReview: return .research
        case .other: return .other
        }
    }

    var title: String {
        switch self {
        case .instagram: return "Instagram"
        case .x: return "X (Twitter)"
        case .linkedin: return "LinkedIn"
        case .github: return "GitHub"
        case .facebook: return "Facebook"
        case .youtube: return "YouTube"
        case .website: return "Website"
        case .orcid: return "ORCID"
        case .googleScholar: return "Google Scholar"
        case .dblp: return "DBLP"
        case .researchGate: return "ResearchGate"
        case .semanticScholar: return "Semantic Scholar"
        case .openReview: return "OpenReview"
        case .other: return "Other Link"
        }
    }

    var symbol: String {
        switch self {
        case .instagram: return "camera"
        case .x: return "at"
        case .linkedin: return "briefcase"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .facebook: return "person.2"
        case .youtube: return "play.rectangle"
        case .website: return "globe"
        case .orcid: return "person.text.rectangle"
        case .googleScholar: return "graduationcap"
        case .dblp: return "books.vertical"
        case .researchGate: return "flask"
        case .semanticScholar: return "doc.text.magnifyingglass"
        case .openReview: return "checkmark.seal"
        case .other: return "link"
        }
    }

    /// What to type: a handle, an ID or the full link.
    var prompt: String {
        switch self {
        case .instagram, .x, .github: return "@handle or link"
        case .linkedin: return "linkedin.com/in/… or handle"
        case .facebook: return "username or link"
        case .youtube: return "@channel or link"
        case .website, .other: return "https://…"
        case .orcid: return "0000-0000-0000-0000"
        case .googleScholar: return "Scholar profile link or user ID"
        case .dblp: return "dblp.org/pid/… link"
        case .researchGate: return "profile name or link"
        case .semanticScholar: return "author link or ID"
        case .openReview: return "~First_Last1 or link"
        }
    }

    /// The full web address for what was typed.
    func url(for raw: String) -> URL? {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }
        let looksLikeLink = v.contains("://") || v.contains(".") && v.contains("/") || v.hasPrefix("www.")
        if looksLikeLink { return URL(string: v.contains("://") ? v : "https://" + v) }
        if v.hasPrefix("@") && self != .youtube { v.removeFirst() }
        let enc = v.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? v
        let q = v.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? v
        switch self {
        case .instagram: return URL(string: "https://www.instagram.com/\(enc)/")
        case .x: return URL(string: "https://x.com/\(enc)")
        case .linkedin: return URL(string: "https://www.linkedin.com/in/\(enc)/")
        case .github: return URL(string: "https://github.com/\(enc)")
        case .facebook: return URL(string: "https://www.facebook.com/\(enc)")
        case .youtube: return URL(string: "https://www.youtube.com/\(v.hasPrefix("@") ? enc : "@" + enc)")
        case .orcid: return URL(string: "https://orcid.org/\(enc)")
        case .googleScholar: return URL(string: "https://scholar.google.com/citations?user=\(q)")
        case .dblp: return URL(string: "https://dblp.org/pid/\(enc)")
        case .researchGate: return URL(string: "https://www.researchgate.net/profile/\(enc)")
        case .semanticScholar: return URL(string: "https://www.semanticscholar.org/author/\(enc)")
        case .openReview: return URL(string: "https://openreview.net/profile?id=\(q)")
        case .website, .other: return URL(string: "https://\(v)")
        }
    }
}

struct ProfileLink: Identifiable, Codable, Hashable {
    var id = UUID()
    var kind: ProfileLinkKind = .other
    /// Handle, ID or full link, as typed.
    var value = ""
    /// Shown instead of the kind's name, e.g. "Lab Website" (mostly for Other).
    var label = ""

    var title: String { label.isEmpty ? kind.title : label }
    var url: URL? { kind.url(for: value) }

    /// Compact form for display: no scheme, no "www.", no trailing slash.
    var display: String {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://", "http://", "www."] where s.lowercased().hasPrefix(p) { s.removeFirst(p.count) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    init(id: UUID = UUID(), kind: ProfileLinkKind = .other, value: String = "", label: String = "") {
        self.id = id; self.kind = kind; self.value = value; self.label = label
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(.id, default: UUID())
        kind = (try? c.decode(ProfileLinkKind.self, forKey: .kind)) ?? .other
        value = try c.decode(.value, default: "")
        label = try c.decode(.label, default: "")
    }
}

extension Profile {
    /// The profile's social and research links as a browser bookmarks file (Netscape format),
    /// one folder per group. Only public profile links; nothing else from the vault.
    func linksBookmarkFile(now: Date = Date()) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        let stamp = Int(now.timeIntervalSince1970)
        var lines = ["<!DOCTYPE NETSCAPE-Bookmark-file-1>",
                     "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
                     "<TITLE>Bookmarks</TITLE>", "<H1>Bookmarks</H1>", "<DL><p>",
                     "    <DT><H3 ADD_DATE=\"\(stamp)\">Profiles</H3>", "    <DL><p>"]
        for group in ProfileLinkKind.Group.allCases {
            let items = links.filter { $0.kind.group == group }.compactMap { l in l.url.map { (l.title, $0) } }
            guard !items.isEmpty else { continue }
            lines.append("        <DT><H3 ADD_DATE=\"\(stamp)\">\(group == .other ? "Links" : group.rawValue)</H3>")
            lines.append("        <DL><p>")
            for (title, url) in items {
                lines.append("            <DT><A HREF=\"\(esc(url.absoluteString))\" ADD_DATE=\"\(stamp)\">\(esc(title))</A>")
            }
            lines.append("        </DL><p>")
        }
        lines += ["    </DL><p>", "</DL><p>"]
        return lines.joined(separator: "\n") + "\n"
    }
}
