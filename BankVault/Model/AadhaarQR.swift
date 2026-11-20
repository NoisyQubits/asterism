import Foundation

/// Reads the details printed in an Aadhaar QR code, entirely offline.
///
/// Two formats exist:
/// - **Secure QR** (current cards, e-Aadhaar): a long decimal number. It's a big integer whose bytes are a
///   gzip stream; inside, text fields are separated by byte 255, followed by a JPEG 2000 photo and
///   UIDAI's 256-byte signature.
/// - **Old QR** (cards before 2018): XML like `<PrintLetterBarcodeData uid="…" name="…" …/>`.
///
/// The signature isn't verified (that needs UIDAI's certificate); this only fills the form.
struct AadhaarQR: Equatable {
    var name = ""
    var dob = ""            // DD/MM/YYYY
    var sex = ""            // Male / Female / Transgender
    var address = ""
    var careOf = ""
    var fullNumber = ""     // Old QR only
    var lastFour = ""       // Secure QR reference id starts with the last 4 digits
    var photo: Data?        // JPEG 2000, Secure QR only

    /// Number of details found, for "Fill 5 details".
    var count: Int {
        [name, dob, sex, address, fullNumber].filter { !$0.isEmpty }.count + (photo == nil ? 0 : 1)
    }

    static func parse(_ raw: String) -> AadhaarQR? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<") || text.contains("PrintLetterBarcodeData") { return parseXML(text) }
        if text.count > 100, text.allSatisfy(\.isNumber) { return parseSecure(text) }
        return nil
    }

    // MARK: Secure QR

    static func parseSecure(_ digits: String) -> AadhaarQR? {
        guard let bytes = decimalToBytes(digits), let data = gunzip(Data(bytes)) else { return nil }
        let all = [UInt8](data)
        var fields: [String] = []
        var start = 0
        var photoStart = all.count
        // Text fields come first; stop once we've read the VTC field, the rest is the photo.
        for (i, b) in all.enumerated() where b == 255 {
            fields.append(String(decoding: all[start..<i], as: UTF8.self))
            start = i + 1
            let v2 = fields.first.map { $0.hasPrefix("V") && $0.count <= 3 } ?? false
            if fields.count == (v2 ? 18 : 16) { photoStart = start; break }
        }
        guard fields.count >= 16 else { return nil }
        let v2 = fields[0].hasPrefix("V") && fields[0].count <= 3
        let f = v2 ? Array(fields.dropFirst()) : fields
        // f: 0 email/mobile indicator, 1 reference id, 2 name, 3 dob, 4 gender, 5 care of, 6 district,
        //    7 landmark, 8 house, 9 location, 10 pincode, 11 post office, 12 state, 13 street,
        //    14 sub-district, 15 VTC (village/town/city)
        func at(_ i: Int) -> String { i < f.count ? f[i].trimmingCharacters(in: .whitespaces) : "" }

        var qr = AadhaarQR()
        qr.name = at(2)
        qr.dob = normalizeDate(at(3))
        qr.sex = gender(at(4))
        qr.careOf = at(5)
        qr.lastFour = String(at(1).prefix(4)).allSatisfy(\.isNumber) ? String(at(1).prefix(4)) : ""
        qr.address = address(careOf: at(5), house: at(8), street: at(13), landmark: at(7), location: at(9),
                             vtc: at(15), po: at(11), subDistrict: at(14), district: at(6), state: at(12), pincode: at(10))

        // Photo: a JPEG 2000 image after the text, ending at its end-of-codestream marker (FF D9),
        // before the email/mobile hashes and the 256-byte signature.
        let limit = all.count - 256
        if photoStart + 4 < limit {
            var end = limit - 1
            while end > photoStart && !(all[end - 1] == 0xFF && all[end] == 0xD9) { end -= 1 }
            if end > photoStart { qr.photo = Data(all[photoStart...end]) }
        }
        return qr.name.isEmpty ? nil : qr
    }

    /// Converts a big decimal number to its big-endian bytes.
    static func decimalToBytes(_ digits: String) -> [UInt8]? {
        var number = digits.compactMap(\.wholeNumberValue)
        guard number.count == digits.count, !number.isEmpty else { return nil }
        var out: [UInt8] = []
        while !(number.count == 1 && number[0] == 0) && !number.isEmpty {
            var quotient: [Int] = []
            quotient.reserveCapacity(number.count)
            var remainder = 0
            for d in number {
                let cur = remainder * 10 + d
                let q = cur / 256
                remainder = cur % 256
                if !(quotient.isEmpty && q == 0) { quotient.append(q) }
            }
            out.append(UInt8(remainder))
            number = quotient.isEmpty ? [0] : quotient
        }
        return out.reversed()
    }

    /// Unwraps a gzip stream (RFC 1952) using the system's raw-deflate decoder.
    static func gunzip(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 0x04 != 0 { guard i + 2 <= b.count else { return nil }; i += 2 + (Int(b[i]) | (Int(b[i + 1]) << 8)) }
        if flags & 0x08 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 }
        if flags & 0x10 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 }
        if flags & 0x02 != 0 { i += 2 }
        guard i < b.count - 8 else { return nil }
        let deflate = Data(b[i..<(b.count - 8)])
        return try? (deflate as NSData).decompressed(using: .zlib) as Data
    }

    // MARK: Old XML QR

    static func parseXML(_ xml: String) -> AadhaarQR? {
        func attr(_ name: String) -> String {
            guard let r = xml.range(of: #"\b\#(name)\s*=\s*"([^"]*)""#, options: .regularExpression) else { return "" }
            let match = String(xml[r])
            guard let q = match.firstIndex(of: "\"") else { return "" }
            return String(match[match.index(after: q)...].dropLast())
        }
        var qr = AadhaarQR()
        qr.fullNumber = attr("uid").filter(\.isNumber)
        qr.name = attr("name")
        qr.sex = gender(attr("gender"))
        qr.dob = normalizeDate(attr("dob"))
        qr.careOf = attr("co")
        qr.address = address(careOf: attr("co"), house: attr("house"), street: attr("street"), landmark: attr("lm"),
                             location: attr("loc"), vtc: attr("vtc"), po: attr("po"), subDistrict: attr("subdist"),
                             district: attr("dist"), state: attr("state"), pincode: attr("pc"))
        return qr.name.isEmpty && qr.fullNumber.isEmpty ? nil : qr
    }

    // MARK: Helpers

    static func gender(_ raw: String) -> String {
        switch raw.uppercased().prefix(1) {
        case "M": return "Male"
        case "F": return "Female"
        case "T": return "Transgender"
        default: return ""
        }
    }

    /// "14-03-1998", "14/03/1998" or "1998-03-14" → "14/03/1998".
    static func normalizeDate(_ raw: String) -> String {
        let parts = raw.split(whereSeparator: { $0 == "-" || $0 == "/" }).map(String.init)
        guard parts.count == 3 else { return "" }
        let (d, m, y) = parts[0].count == 4 ? (parts[2], parts[1], parts[0]) : (parts[0], parts[1], parts[2])
        let text = String(format: "%02d/%02d/%04d", Int(d) ?? 0, Int(m) ?? 0, Int(y) ?? 0)
        return DocDate.parse(text) == nil ? "" : text
    }

    static func address(careOf: String, house: String, street: String, landmark: String, location: String, vtc: String,
                        po: String, subDistrict: String, district: String, state: String, pincode: String) -> String {
        var parts: [String] = []
        for p in [careOf, house, street, landmark, location, vtc, po, subDistrict, district, state] {
            let t = p.trimmingCharacters(in: .whitespaces)
            // Village, PO and sub-district are often the same name; print it once.
            if !t.isEmpty, !parts.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { parts.append(t) }
        }
        var text = parts.joined(separator: ", ")
        if !pincode.isEmpty { text += (text.isEmpty ? "" : " - ") + pincode }
        return text
    }
}
