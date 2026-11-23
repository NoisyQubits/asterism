import Foundation

// Identity documents (Aadhaar, PAN, passport, licence…). Each kind declares its own fields, so the
// editor and the detail page show exactly what's printed on that document. Lives only inside the
// encrypted payload, images included.

enum DocumentKind: String, Codable, CaseIterable, Identifiable {
    case aadhaar, pan, passport, drivingLicence, voterID, studentID, vehicleRC, insurance, investment, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .aadhaar: return "Aadhaar Card"
        case .pan: return "PAN Card"
        case .passport: return "Passport"
        case .drivingLicence: return "Driving Licence"
        case .voterID: return "Voter ID"
        case .studentID: return "Student ID"
        case .vehicleRC: return "Vehicle RC"
        case .insurance: return "Insurance Policy"
        case .investment: return "Investment"
        case .other: return "Other Document"
        }
    }

    var shortTitle: String {
        switch self {
        case .aadhaar: return "Aadhaar"
        case .pan: return "PAN"
        case .passport: return "Passport"
        case .drivingLicence: return "Licence"
        case .voterID: return "Voter ID"
        case .studentID: return "Student ID"
        case .vehicleRC: return "RC"
        case .insurance: return "Insurance"
        case .investment: return "Investment"
        case .other: return "Other"
        }
    }

    var issuer: String {
        switch self {
        case .aadhaar: return "Government of India"
        case .pan: return "Income Tax Department"
        case .passport: return "Republic of India"
        case .drivingLicence: return "Transport Department"
        case .voterID: return "Election Commission of India"
        case .studentID: return "Student Identity Card"
        case .vehicleRC: return "Certificate of Registration"
        case .insurance: return "Insurance Policy"
        case .investment: return "Savings & Investments"
        case .other: return "Document"
        }
    }

    var icon: String {
        switch self {
        case .aadhaar: return "person.text.rectangle.fill"
        case .pan: return "indianrupeesign.square.fill"
        case .passport: return "globe.asia.australia.fill"
        case .drivingLicence: return "car.fill"
        case .voterID: return "checkmark.seal.fill"
        case .studentID: return "graduationcap.fill"
        case .vehicleRC: return "car.side.fill"
        case .insurance: return "cross.case.fill"
        case .investment: return "chart.line.uptrend.xyaxis"
        case .other: return "doc.text.fill"
        }
    }

    /// Label on copy buttons for the main number.
    var numberCopyLabel: String {
        switch self {
        case .insurance: return "Policy No."
        case .investment: return "Account No."
        case .other: return "Number"
        default: return "\(shortTitle) No."
        }
    }

    /// Whether the card shows a photo of the holder.
    var showsPhoto: Bool { imageSlots.contains(.photo) }

    /// Label of the main identifier.
    var numberLabel: String {
        switch self {
        case .aadhaar: return "Aadhaar Number"
        case .pan: return "PAN"
        case .passport: return "Passport Number"
        case .drivingLicence: return "DL Number"
        case .voterID: return "EPIC Number"
        case .studentID: return "Student ID"
        case .vehicleRC: return "Registration No."
        case .insurance: return "Policy Number"
        case .investment: return "Account / UAN / PRAN / Folio"
        case .other: return "Document Number"
        }
    }

    var numberPrompt: String {
        switch self {
        case .aadhaar: return "1234 5678 9012"
        case .pan: return "ABCDE1234F"
        case .passport: return "A1234567"
        case .drivingLicence: return "GJ01 20190012345"
        case .voterID: return "ABC1234567"
        case .studentID: return "Enrolment / roll no."
        case .vehicleRC: return "GJ01AB1234"
        case .insurance: return "Policy no."
        case .investment: return "Account, UAN, PRAN or folio no."
        case .other: return "Number"
        }
    }

    /// Fields in the order they're printed on the document. The number is handled separately.
    var fields: [DocField] {
        switch self {
        case .aadhaar:
            return [.name, .dob, .sex, .text("vid", "Virtual ID (VID)", icon: "number", prompt: "16 digits", mono: true),
                    .mobile, .address]
        case .pan:
            return [.name, .text("fatherName", "Father's Name", icon: "person.2"), .dob]
        case .passport:
            return [.text("surname", "Surname", icon: "person"), .text("givenNames", "Given Names", icon: "person"),
                    .choice("type", "Type", icon: "doc.plaintext", ["P", "D", "S"]),
                    .text("countryCode", "Country Code", icon: "flag", prompt: "IND"),
                    .text("nationality", "Nationality", icon: "flag", prompt: "Indian"),
                    .sex, .dob,
                    .text("placeOfBirth", "Place of Birth", icon: "mappin.and.ellipse"),
                    .text("placeOfIssue", "Place of Issue", icon: "building.2"),
                    .issueDate, .expiryDate(label: "Date of Expiry"),
                    .text("fileNumber", "File Number", icon: "folder", mono: true),
                    .text("fatherName", "Father / Legal Guardian", icon: "person.2"),
                    .text("motherName", "Mother's Name", icon: "person.2"),
                    .text("spouseName", "Spouse's Name", icon: "heart"),
                    .address]
        case .drivingLicence:
            return [.name, .dob, .bloodGroup,
                    .relation(["Son of", "Daughter of", "Wife of"]),
                    .issueDate, .expiryDate(label: "Valid Till (NT)"),
                    .date("validityTR", "Valid Till (TR)"),
                    .multiChoice("vehicleClasses", "Vehicle Classes", icon: "car.2",
                                 ["MCWOG", "MCWG", "LMV", "LMV-NT", "LMV-TR", "TRANS", "HMV", "e-RIKSHAW"]),
                    .toggle("organDonor", "Organ Donor", icon: "heart.text.square"),
                    .text("authority", "Issuing Authority", icon: "building.2", prompt: "RTO Ahmedabad"),
                    .address]
        case .voterID:
            return [.name, .relation(["Father's Name", "Mother's Name", "Husband's Name"]), .sex, .dob,
                    .text("constituency", "Assembly Constituency", icon: "map"),
                    .text("partNumber", "Part No. / Serial No.", icon: "number"),
                    .issueDate, .address]
        case .studentID:
            return [.name,
                    .text("institute", "Institute", icon: "building.columns", prompt: "College / university"),
                    .text("program", "Program", icon: "book", prompt: "MTech ICT Software Systems"),
                    .text("batch", "Batch / Year", icon: "calendar.badge.clock", prompt: "2024–26"),
                    .dob, .bloodGroup,
                    .text("height", "Height (cm)", icon: "ruler", prompt: "175", mono: true),
                    .text("idMark", "ID Mark", icon: "eye", prompt: "Mole on left cheek"),
                    .expiryDate(label: "Valid Upto"),
                    .mobile,
                    .text("emergencyContact", "Emergency Contact", icon: "phone.badge.waveform", prompt: "Name, phone"),
                    .address]
        case .vehicleRC:
            return [.text("name", "Owner", icon: "person"),
                    .text("makeModel", "Make / Model", icon: "car", prompt: "Maruti Swift VXI"),
                    .choice("fuel", "Fuel", icon: "fuelpump", ["Petrol", "Diesel", "CNG", "Electric", "Hybrid"]),
                    .text("chassis", "Chassis No.", icon: "barcode", mono: true),
                    .text("engine", "Engine No.", icon: "engine.combustion", mono: true),
                    .date("registrationDate", "Registration Date"),
                    .expiryDate(label: "Valid Upto"),
                    .date("insuranceExpiry", "Insurance Valid Till"),
                    .date("pucExpiry", "PUC Valid Till"),
                    .address]
        case .insurance:
            return [.choice("policyType", "Type", icon: "square.grid.2x2", ["Life", "Term", "Health", "Vehicle", "Travel", "Home", "Other"]),
                    .text("insurer", "Insurer", icon: "building.2", prompt: "LIC, Star Health…"),
                    .text("plan", "Plan", icon: "doc.plaintext", prompt: "Jeevan Anand, Family Floater…"),
                    .text("name", "Policy Holder", icon: "person"),
                    .text("insured", "Insured Members", icon: "person.3", prompt: "Self, spouse, children"),
                    .text("nominee", "Nominee", icon: "person.2"),
                    .text("cover", "Sum Assured / Cover (₹)", icon: "indianrupeesign.circle", prompt: "10,00,000", mono: true),
                    .text("premium", "Premium (₹)", icon: "indianrupeesign", prompt: "12,500", mono: true),
                    .choice("frequency", "Premium Paid", icon: "repeat", ["Monthly", "Quarterly", "Half-yearly", "Yearly", "Single"]),
                    .date(DocKeys.premiumDue, "Next Premium Due", icon: "calendar.badge.clock"),
                    .date("startDate", "Start Date"),
                    .expiryDate(label: "Valid Till / Maturity"),
                    .text("tpa", "TPA", icon: "cross.case", prompt: "Health India TPA"),
                    .text("memberID", "TPA / Member ID", icon: "person.text.rectangle", mono: true),
                    .text("helpline", "Agent / Helpline", icon: "phone", prompt: "Name, phone")]
        case .investment:
            return [.choice("investmentType", "Type", icon: "square.grid.2x2",
                            ["EPF", "PPF", "NPS", "Demat", "Mutual Fund", "Fixed Deposit", "Bonds", "Other"]),
                    .text("institution", "Held With", icon: "building.columns", prompt: "EPFO, SBI, Zerodha, CAMS…"),
                    .text("name", "Account Holder", icon: "person"),
                    .text("dpID", "DP ID / Branch / Scheme", icon: "number", mono: true),
                    .text("nominee", "Nominee", icon: "person.2"),
                    .text("linkedBank", "Linked Bank Account", icon: "building.columns.circle", prompt: "Bank, last 4 digits"),
                    .text("amount", "Amount / Contribution (₹)", icon: "indianrupeesign", mono: true),
                    .date("openedOn", "Opened On"),
                    .expiryDate(label: "Maturity Date")]
        case .other:
            return [.text("title", "Document Name", icon: "textformat", prompt: "Ration Card, ABHA, Birth Certificate…"),
                    .name, .text("authority", "Issued By", icon: "building.2"), .dob,
                    .issueDate, .expiryDate(label: "Valid Till"), .address]
        }
    }

    var imageSlots: [DocImageSlot] {
        switch self {
        case .aadhaar: return [.front, .back, .qr, .photo]
        case .pan: return [.front, .back, .signature, .qr, .photo]
        case .passport: return [.front, .back, .photo, .signature]
        case .drivingLicence: return [.front, .back, .qr, .photo, .signature]
        case .voterID: return [.front, .back, .photo]
        case .studentID: return [.front, .back, .qr, .signature, .photo]
        case .vehicleRC: return [.front, .back, .qr]
        case .insurance, .investment: return [.front, .back]
        case .other: return [.front, .back, .qr, .photo, .signature]
        }
    }

    // MARK: Number format

    /// Canonical form stored and copied: no spaces for numeric IDs, upper case where letters are used.
    func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .aadhaar: return trimmed.filter(\.isNumber)
        case .pan, .passport, .voterID, .vehicleRC: return trimmed.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        case .drivingLicence: return trimmed.uppercased()
        case .studentID, .insurance, .investment, .other: return trimmed
        }
    }

    /// How the number reads on the card.
    func display(_ number: String) -> String {
        switch self {
        case .aadhaar where number.count == 12 && number.allSatisfy(\.isNumber):
            return stride(from: 0, to: 12, by: 4).map { i in
                String(number.dropFirst(i).prefix(4))
            }.joined(separator: " ")
        default: return number
        }
    }

    /// A gentle hint when the number doesn't look like this kind of document. Saving is never blocked.
    func numberWarning(_ raw: String) -> String? {
        let n = normalize(raw)
        guard !n.isEmpty else { return nil }
        switch self {
        case .aadhaar:
            if n.count != 12 { return "Aadhaar numbers have 12 digits (\(n.count) entered)." }
            if n.first == "0" || n.first == "1" || !Verhoeff.validate(n) { return "This doesn't pass the Aadhaar checksum. Check for a typo." }
        case .pan:
            if n.range(of: #"^[A-Z]{5}[0-9]{4}[A-Z]$"#, options: .regularExpression) == nil {
                return "PAN looks like ABCDE1234F: 5 letters, 4 digits, 1 letter."
            }
        case .passport:
            if n.range(of: #"^[A-Z][0-9]{7}$"#, options: .regularExpression) == nil {
                return "Indian passport numbers are 1 letter followed by 7 digits."
            }
        case .voterID:
            if n.range(of: #"^[A-Z]{3}[0-9]{7}$"#, options: .regularExpression) == nil {
                return "EPIC numbers are usually 3 letters followed by 7 digits."
            }
        case .drivingLicence:
            let compact = n.filter { $0.isLetter || $0.isNumber }
            if compact.range(of: #"^[A-Z]{2}[0-9]{2}[0-9A-Z]{9,12}$"#, options: .regularExpression) == nil {
                return "DL numbers usually look like GJ01 20190012345."
            }
        case .vehicleRC:
            if n.range(of: #"^([A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}|[0-9]{2}BH[0-9]{4}[A-Z]{1,2})$"#, options: .regularExpression) == nil {
                return "Registration numbers usually look like GJ01AB1234."
            }
        case .studentID, .insurance, .investment, .other: break
        }
        return nil
    }
}

// MARK: - Field schema

struct DocField: Identifiable {
    enum FieldType {
        case text(mono: Bool)
        case date
        case multiline
        case choice([String])
        case multiChoice([String])
        case toggle
        /// "Son of / Wife of …": the option is stored under `key + ".type"`, the name under `key`.
        case relation([String])
    }

    let key: String
    let label: String
    let icon: String
    var type: FieldType = .text(mono: false)
    var prompt: String?
    var id: String { key }

    static func text(_ key: String, _ label: String, icon: String, prompt: String? = nil, mono: Bool = false) -> DocField {
        DocField(key: key, label: label, icon: icon, type: .text(mono: mono), prompt: prompt)
    }
    static func date(_ key: String, _ label: String, icon: String = "calendar") -> DocField {
        DocField(key: key, label: label, icon: icon, type: .date, prompt: "DD/MM/YYYY")
    }
    static func choice(_ key: String, _ label: String, icon: String, _ options: [String]) -> DocField {
        DocField(key: key, label: label, icon: icon, type: .choice(options))
    }
    static func multiChoice(_ key: String, _ label: String, icon: String, _ options: [String]) -> DocField {
        DocField(key: key, label: label, icon: icon, type: .multiChoice(options))
    }
    static func toggle(_ key: String, _ label: String, icon: String) -> DocField {
        DocField(key: key, label: label, icon: icon, type: .toggle)
    }
    static func relation(_ options: [String]) -> DocField {
        DocField(key: "relation", label: "Relation", icon: "person.2", type: .relation(options), prompt: "Name")
    }

    static let name = text("name", "Name", icon: "person", prompt: "As printed")
    static let dob = date("dob", "Date of Birth", icon: "gift")
    static let sex = choice("sex", "Sex", icon: "person.fill.questionmark", ["Male", "Female", "Transgender"])
    static let bloodGroup = choice("bloodGroup", "Blood Group", icon: "drop", ["A+", "A−", "B+", "B−", "AB+", "AB−", "O+", "O−"])
    static let mobile = text("mobile", "Linked Mobile", icon: "phone", prompt: "+91 …", mono: true)
    static let address = DocField(key: "address", label: "Address", icon: "house", type: .multiline)
    static let issueDate = date("issueDate", "Date of Issue")
    static func expiryDate(label: String) -> DocField { date(DocKeys.expiry, label, icon: "calendar.badge.exclamationmark") }

    var isDate: Bool { if case .date = type { return true } else { return false } }
}

enum DocKeys {
    static let expiry = "expiryDate"
    static let number = "number"
    /// Dates that are tracked for renewal reminders and shown in the Validity section.
    static let premiumDue = "premiumDue"
    static let validity: Set<String> = ["expiryDate", "validityTR", "insuranceExpiry", "pucExpiry", premiumDue]
}

enum DocImageSlot: String, Codable, CaseIterable, Identifiable {
    case front, back, qr, photo, signature
    var id: String { rawValue }

    var title: String {
        switch self {
        case .front: return "Front"
        case .back: return "Back"
        case .qr: return "QR Code"
        case .photo: return "Photo"
        case .signature: return "Signature"
        }
    }

    var icon: String {
        switch self {
        case .front: return "rectangle.portrait.on.rectangle.portrait"
        case .back: return "rectangle.portrait.on.rectangle.portrait.fill"
        case .qr: return "qrcode"
        case .photo: return "person.crop.square"
        case .signature: return "signature"
        }
    }

    /// QR codes and signatures are line art: kept lossless so they stay scannable and crisp.
    var lossless: Bool { self == .qr || self == .signature }
}

struct DocImage: Identifiable, Codable, Hashable {
    var id = UUID()
    var slot: DocImageSlot
    var data: Data
    var addedAt = Date()
}

// MARK: - Document

struct IDDocument: Identifiable, Codable, Hashable {
    var id = UUID()
    var kind: DocumentKind = .aadhaar
    /// Optional label such as "Mom's Aadhaar". Falls back to the document's name.
    var nickname = ""
    var number = ""
    var fields: [String: String] = [:]
    var images: [DocImage] = []
    /// The raw text inside the document's QR code (what a scanner app shows). The QR is redrawn from it.
    var qrText = ""
    var notes = ""
    var customFields: [CustomField] = []
    var createdAt = Date()
    var updatedAt = Date()

    init(kind: DocumentKind) { self.kind = kind }

    subscript(key: String) -> String {
        get { fields[key] ?? "" }
        set {
            let v = newValue
            if v.isEmpty { fields[key] = nil } else { fields[key] = v }
        }
    }

    var holderName: String {
        if !self["name"].isEmpty { return self["name"] }
        return [self["givenNames"], self["surname"]].filter { !$0.isEmpty }.joined(separator: " ")
    }

    var displayName: String {
        if !nickname.isEmpty { return nickname }
        if kind == .other, !self["title"].isEmpty { return self["title"] }
        let parts: [String]
        switch kind {
        case .insurance: parts = [self["insurer"], self["plan"]]
        case .investment: parts = [self["investmentType"], self["institution"]]
        default: parts = []
        }
        let named = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return named.isEmpty ? kind.title : named
    }

    /// The small line at the top of the card.
    var cardIssuer: String {
        switch kind {
        case .studentID where !self["institute"].isEmpty: return self["institute"]
        case .insurance where !self["policyType"].isEmpty: return "\(self["policyType"]) Insurance"
        default: return kind.issuer
        }
    }

    var lastFour: String { String(number.filter { $0.isLetter || $0.isNumber }.suffix(4)) }

    var subtitle: String {
        [nickname.isEmpty ? "" : kind.shortTitle, holderName, lastFour.isEmpty ? "" : "••\(lastFour)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func image(_ slot: DocImageSlot) -> DocImage? { images.first { $0.slot == slot } }

    var expiry: Date? { DocDate.parse(self[DocKeys.expiry]) }

    /// Every dated validity on the document (licence TR validity, insurance, PUC…), for reminders.
    var validities: [(label: String, date: Date)] {
        kind.fields.compactMap { f in
            guard f.isDate, DocKeys.validity.contains(f.key),
                  let d = DocDate.parse(self[f.key]) else { return nil }
            return (f.label, d)
        }
    }
}

extension IDDocument {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(.kind, default: .other)
        nickname = try c.decode(.nickname, default: "")
        number = try c.decode(.number, default: "")
        fields = try c.decode(.fields, default: [:])
        images = try c.decode(.images, default: [])
        qrText = try c.decode(.qrText, default: "")
        notes = try c.decode(.notes, default: "")
        customFields = try c.decode(.customFields, default: [])
        createdAt = try c.decode(.createdAt, default: Date())
        updatedAt = try c.decode(.updatedAt, default: Date())
    }
}

// MARK: - Dates as printed (DD/MM/YYYY)

enum DocDate {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "dd/MM/yyyy"
        f.isLenient = false
        return f
    }()

    static func parse(_ text: String) -> Date? {
        guard text.count == 10 else { return nil }
        return formatter.date(from: text)
    }

    static func format(_ date: Date) -> String { formatter.string(from: date) }

    /// Formats typing into DD/MM/YYYY: digits only, slashes inserted automatically.
    static func mask(_ typed: String) -> String {
        let digits = typed.filter(\.isNumber).prefix(8)
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i == 2 || i == 4 { out.append("/") }
            out.append(ch)
        }
        return out
    }

    static func age(from dob: Date, now: Date = Date()) -> Int? {
        Calendar.current.dateComponents([.year], from: dob, to: now).year
    }

    /// "in 3 years", "expired 2 months ago".
    static func relative(_ date: Date, now: Date = Date()) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.dateTimeStyle = .named
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now),
                                                   to: Calendar.current.startOfDay(for: date)).day ?? 0
        if days == 0 { return "today" }
        let ad = abs(days)
        var parts = DateComponents()
        if ad < 45 { parts.day = days }
        else if ad < 730 { parts.month = Int((Double(days) / 30.4).rounded()) }
        else { parts.year = Int((Double(days) / 365.25).rounded()) }
        return f.localizedString(from: parts)
    }
}

// MARK: - Aadhaar checksum

/// Verhoeff check digit, used by UIDAI for the last digit of an Aadhaar number.
enum Verhoeff {
    private static let d: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 2, 3, 4, 0, 6, 7, 8, 9, 5], [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
        [3, 4, 0, 1, 2, 8, 9, 5, 6, 7], [4, 0, 1, 2, 3, 9, 5, 6, 7, 8], [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
        [6, 5, 9, 8, 7, 1, 0, 4, 3, 2], [7, 6, 5, 9, 8, 2, 1, 0, 4, 3], [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
        [9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
    ]
    private static let p: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 5, 7, 6, 2, 8, 3, 0, 9, 4], [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
        [8, 9, 1, 6, 0, 4, 3, 5, 2, 7], [9, 4, 5, 3, 1, 2, 6, 8, 7, 0], [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
        [2, 7, 9, 3, 8, 0, 6, 4, 1, 5], [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
    ]

    static func validate(_ number: String) -> Bool {
        let digits = number.compactMap(\.wholeNumberValue)
        guard digits.count == number.count, !digits.isEmpty else { return false }
        var c = 0
        for (i, digit) in digits.reversed().enumerated() {
            c = d[c][p[i % 8][digit]]
        }
        return c == 0
    }
}
