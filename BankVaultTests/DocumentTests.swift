import PDFKit
import XCTest
@testable import BankVault

final class DocumentTests: XCTestCase {
    func testVerhoeff() {
        XCTAssertTrue(Verhoeff.validate("234123412346"))
        XCTAssertFalse(Verhoeff.validate("234123412345"))
        XCTAssertFalse(Verhoeff.validate("23412341234a"))
    }

    func testAadhaarFormatting() {
        let k = DocumentKind.aadhaar
        XCTAssertEqual(k.normalize(" 2341 2341 2346 "), "234123412346")
        XCTAssertEqual(k.display("234123412346"), "2341 2341 2346")
        XCTAssertNil(k.numberWarning("2341 2341 2346"))
        XCTAssertNotNil(k.numberWarning("2341 2341 2345"))
        XCTAssertNotNil(k.numberWarning("1234"))
    }

    func testPANAndPassportHints() {
        XCTAssertEqual(DocumentKind.pan.normalize("abcde 1234f"), "ABCDE1234F")
        XCTAssertNil(DocumentKind.pan.numberWarning("abcde1234f"))
        XCTAssertNotNil(DocumentKind.pan.numberWarning("ABCD1234F"))
        XCTAssertNil(DocumentKind.passport.numberWarning("z1234567"))
        XCTAssertNil(DocumentKind.drivingLicence.numberWarning("GJ01 20190012345"))
    }

    func testDateMaskAndParse() {
        XCTAssertEqual(DocDate.mask("14031998"), "14/03/1998")
        XCTAssertEqual(DocDate.mask("14/0"), "14/0")
        XCTAssertEqual(DocDate.mask("1403199812"), "14/03/1998")
        XCTAssertNotNil(DocDate.parse("29/02/2024"))
        XCTAssertNil(DocDate.parse("31/02/2024"))
        XCTAssertNil(DocDate.parse("14/03"))
    }

    func testExpiryStatus() {
        let now = DocDate.parse("01/01/2026")!
        XCTAssertEqual(ExpiryStatus(DocDate.parse("31/12/2025"), now: now), .expired)
        XCTAssertEqual(ExpiryStatus(DocDate.parse("15/02/2026"), now: now), .soon)
        XCTAssertEqual(ExpiryStatus(DocDate.parse("01/01/2030"), now: now), .valid)
    }

    /// Vaults saved before Documents existed must still open.
    func testOldVaultWithoutDocumentsDecodes() throws {
        let json = #"{"schemaVersion":1,"banks":[],"cards":[],"otherItems":[],"activity":[]}"#
        let contents = try JSONDecoder().decode(VaultContents.self, from: Data(json.utf8))
        XCTAssertTrue(contents.documents.isEmpty)
    }

    func testDocumentRoundTrip() throws {
        var doc = IDDocument(kind: .drivingLicence)
        doc.number = "GJ01 20190012345"
        doc["vehicleClasses"] = "MCWG,LMV"
        doc.images = [DocImage(slot: .qr, data: Data([1, 2, 3]))]
        var contents = VaultContents()
        contents.documents = [doc]
        let decoded = try JSONDecoder().decode(VaultContents.self, from: JSONEncoder().encode(contents))
        XCTAssertEqual(decoded.documents, [doc])
        XCTAssertNotNil(decoded.documents[0].image(.qr))
    }
}

final class AadhaarQRTests: XCTestCase {
    private func bytesToDecimal(_ bytes: [UInt8]) -> String {
        var digits: [Int] = [0]
        for byte in bytes {
            var carry = Int(byte)
            for i in stride(from: digits.count - 1, through: 0, by: -1) {
                let v = digits[i] * 256 + carry
                digits[i] = v % 10
                carry = v / 10
            }
            while carry > 0 { digits.insert(carry % 10, at: 0); carry /= 10 }
        }
        return digits.map(String.init).joined()
    }

    private func secureQR(fields: [String], photo: [UInt8]) throws -> String {
        var payload: [UInt8] = []
        for f in fields { payload += Array(f.utf8) + [255] }
        payload += photo + [UInt8](repeating: 7, count: 256)
        let deflated = try (Data(payload) as NSData).compressed(using: .zlib) as Data
        let gzip = [0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3] + [UInt8](deflated) + [UInt8](repeating: 0, count: 8)
        return bytesToDecimal(gzip)
    }

    func testDecimalRoundTrip() {
        XCTAssertEqual(AadhaarQR.decimalToBytes("65535"), [0xFF, 0xFF])
        XCTAssertEqual(AadhaarQR.decimalToBytes("256"), [1, 0])
    }

    func testSecureQRV2() throws {
        let fields = ["V2", "2", "234520190101000000", "Alex Doe", "14-03-1998", "M", "S/O: Sam Doe", "Ahmedabad",
                      "Near Park", "12", "Navrangpura", "380009", "Navrangpura", "Gujarat", "Demo Street", "Ahmedabad City",
                      "Ahmedabad", "1234"]
        let photo: [UInt8] = [0xFF, 0x4F, 0xFF, 0x51, 1, 2, 3, 0xFF, 0xD9]
        let qr = try XCTUnwrap(AadhaarQR.parse(try secureQR(fields: fields, photo: photo)))
        XCTAssertEqual(qr.name, "Alex Doe")
        XCTAssertEqual(qr.dob, "14/03/1998")
        XCTAssertEqual(qr.sex, "Male")
        XCTAssertEqual(qr.lastFour, "2345")
        XCTAssertTrue(qr.address.hasPrefix("S/O: Sam Doe, 12, Demo Street"))
        XCTAssertTrue(qr.address.hasSuffix("Gujarat - 380009"))
        XCTAssertEqual(qr.photo.map { [UInt8]($0) }, photo)
    }

    func testOldXMLQR() throws {
        let xml = #"<?xml version="1.0" encoding="UTF-8"?><PrintLetterBarcodeData uid="234123412346" name="Alex Doe" gender="F" yob="1998" co="D/O Sam Doe" house="12" street="Demo Street" vtc="Ahmedabad" dist="Ahmedabad" state="Gujarat" pc="380009" dob="14/03/1998"/>"#
        let qr = try XCTUnwrap(AadhaarQR.parse(xml))
        XCTAssertEqual(qr.fullNumber, "234123412346")
        XCTAssertEqual(qr.sex, "Female")
        XCTAssertEqual(qr.dob, "14/03/1998")
        XCTAssertEqual(qr.address, "D/O Sam Doe, 12, Demo Street, Ahmedabad, Gujarat - 380009")
    }

    func testPlainTextIsNotAadhaar() {
        XCTAssertNil(AadhaarQR.parse("https://example.com/student/12345"))
    }
}

final class BackupCodeTests: XCTestCase {
    func testGoogleTwoColumns() {
        let text = """
        BACKUP VERIFICATION CODES
        alex@example.com

        1. 1234 5678    6. 2345 6789
        2. 3456 7890    7. 4567 8901

        (Each code can be used only once.)
        Generated Nov 17, 2026
        """
        XCTAssertEqual(BackupCodeParser.parse(text), ["1234 5678", "2345 6789", "3456 7890", "4567 8901"])
    }

    func testDiscordAndGitHub() {
        XCTAssertEqual(BackupCodeParser.parse("Discord backup codes\n* a1b2-c3d4\n* e5f6-g7h8\n"), ["a1b2-c3d4", "e5f6-g7h8"])
        XCTAssertEqual(BackupCodeParser.parse("0a1b2-c3d4e\n5f6a7-b8c9d"), ["0a1b2-c3d4e", "5f6a7-b8c9d"])
        XCTAssertEqual(BackupCodeParser.parse("abc123, def456; ghi789"), ["abc123", "def456", "ghi789"])
    }

    func testTakeNext() {
        var item = OtherItem()
        item.backupCodes = ["111111", "222222"].map { BackupCode(code: $0) }
        XCTAssertEqual(item.takeNextBackupCode(), "111111")
        XCTAssertEqual(item.unusedBackupCodes.count, 1)
        XCTAssertEqual(item.takeNextBackupCode(), "222222")
        XCTAssertNil(item.takeNextBackupCode())
    }

    func testOldItemsDecodeWithoutCodes() throws {
        let json = #"{"id":"\#(UUID().uuidString)","title":"Old"}"#
        let item = try JSONDecoder().decode(OtherItem.self, from: Data(json.utf8))
        XCTAssertTrue(item.backupCodes.isEmpty)
    }
}

final class PasswordGeneratorTests: XCTestCase {
    /// Deterministic generator so results can be checked.
    struct SeededRNG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    func testWordsFirstUsesListsInOrder() {
        var r = PasswordRecipe()
        r.words = ["Alpha", "Bravo", "Charlie"]
        r.numbers = ["1101", "2005"]
        r.symbols = "!"
        var rng = SeededRNG(state: 1)
        for _ in 0..<50 {
            let p = PasswordGenerator.generate(r, using: &rng)
            XCTAssertEqual(p.pieces.map(\.kind), [.word, .word, .number, .symbol])
            XCTAssertNotEqual(p.pieces[0].text, p.pieces[1].text, "words differ while the list allows")
            XCTAssertTrue(r.words.contains(p.pieces[0].text))
            XCTAssertTrue(r.numbers.contains(p.pieces[2].text))
            XCTAssertEqual(p.pieces[3].text, "!")
        }
    }

    func testSeparatorCaseAndRandomDigits() {
        var r = PasswordRecipe()
        r.words = ["slantie"]
        r.numbers = []
        r.numberCount = 0
        r.randomDigits = 3
        r.symbolCount = 0
        r.wordCount = 1
        r.letterCase = .upper
        r.separator = "-"
        var rng = SeededRNG(state: 7)
        let text = PasswordGenerator.generate(r, using: &rng).text
        XCTAssertTrue(text.hasPrefix("SLANTIE-"))
        XCTAssertEqual(text.count, "SLANTIE-".count + 3)
        XCTAssertTrue(text.suffix(3).allSatisfy(\.isNumber))
    }

    func testEmptyListsStillProduceAPassword() {
        let p = PasswordGenerator.generate(PasswordRecipe())
        XCTAssertEqual(p.text.count, 5 + 5 + 4 + 1)
    }

    func testBitsAndList() {
        var r = PasswordRecipe()
        r.words = ["A", "B", "C", "D"]
        r.numbers = ["1", "2"]
        r.symbols = "!@#$"
        // 4·3 word picks, 2 numbers, 4 symbols → log2(12·2·4) ≈ 6.58
        XCTAssertEqual(PasswordGenerator.bits(r), log2(96), accuracy: 0.001)
        XCTAssertEqual(PasswordRecipe.splitList("DAU, SPC ICT\nAther;;"), ["DAU", "SPC", "ICT", "Ather"])
        var list = ["DAU"]
        XCTAssertEqual(PasswordRecipe.add(["dau", "SPC"], to: &list), 1)
        XCTAssertEqual(r.symbolSet, ["!", "@", "#", "$"])
    }

    func testOldVaultDecodesWithoutGenerator() throws {
        let json = #"{"schemaVersion":1,"banks":[]}"#.data(using: .utf8)!
        let c = try JSONDecoder().decode(VaultContents.self, from: json)
        XCTAssertEqual(c.generator, PasswordRecipe())
    }
}

final class AuthenticatorImportTests: XCTestCase {
    private func varint(_ v: UInt64) -> [UInt8] {
        var v = v, o: [UInt8] = []
        repeat { var b = UInt8(v & 0x7F); v >>= 7; if v > 0 { b |= 0x80 }; o.append(b) } while v > 0
        return o
    }
    private func field(_ n: Int, _ bytes: [UInt8]) -> [UInt8] { varint(UInt64(n << 3 | 2)) + varint(UInt64(bytes.count)) + bytes }
    private func field(_ n: Int, v: UInt64) -> [UInt8] { varint(UInt64(n << 3)) + varint(v) }

    func testGoogleTransferQR() {
        let totp = field(1, Array("12345678901234567890".utf8)) + field(2, Array("Example:alex@example.com".utf8))
            + field(3, Array("Example".utf8)) + field(4, v: 1) + field(5, v: 1) + field(6, v: 2)
        let hotp = field(1, Array("abcdefghij".utf8)) + field(2, Array("bob".utf8)) + field(6, v: 1)
        let payload = field(1, totp) + field(1, hotp) + field(2, v: 1) + field(3, v: 3) + field(4, v: 1)
        let data = Data(payload).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let r = OTPImport.parse("otpauth-migration://offline?data=\(data)")
        XCTAssertEqual(r.accounts.count, 1)
        XCTAssertEqual(r.accounts[0].issuer, "Example")
        XCTAssertEqual(r.accounts[0].name, "alex@example.com")
        XCTAssertEqual(r.skippedCounterBased, 1)
        XCTAssertEqual(r.googleBatch?.index, 2)
        XCTAssertEqual(r.googleBatch?.size, 3)
        // RFC 6238 SHA-1 test vector.
        var a = r.accounts[0]
        a.digits = 8
        XCTAssertEqual(a.totp?.code(at: Date(timeIntervalSince1970: 59)), "94287082")
    }

    func testLinksAndBackups() {
        let links = OTPImport.parse("x otpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP&issuer=GitHub y")
        XCTAssertEqual(links.accounts.first?.issuer, "GitHub")
        XCTAssertEqual(links.accounts.first?.name, "me")
        let aegis = #"{"db":{"entries":[{"type":"totp","name":"me","issuer":"Discord","info":{"secret":"JBSWY3DPEHPK3PXP","algo":"SHA1","digits":6,"period":30}}]}}"#
        XCTAssertEqual(OTPImport.parse(aegis).accounts.map(\.issuer), ["Discord"])
        XCTAssertNotNil(OTPImport.parse(#"{"db":"encrypted"}"#).problem)
        let twofas = #"{"services":[{"name":"Google","secret":"JBSWY3DPEHPK3PXP","otp":{"account":"a@b.c","tokenType":"TOTP"}}]}"#
        XCTAssertEqual(OTPImport.parse(twofas).accounts.first?.issuer, "Google")
        XCTAssertEqual(OTPImport.base32Encode(TOTP.base32Decode("JBSWY3DPEHPK3PXP")!), "JBSWY3DPEHPK3PXP")
    }

    func testMatchingAndDuplicates() {
        var google = OtherItem(kind: .website)
        google.title = "Google"; google.url = "https://accounts.google.com"; google.username = "a@b.c"
        var other = OtherItem(kind: .website)
        other.title = "Netflix"
        var existing = OtherItem(kind: .website)
        existing.title = "GitHub"; existing.totp = SecretValue("otpauth://totp/GitHub?secret=JBSWY3DPEHPK3PXP")
        let items = [google, other, existing]

        let g = OTPAccount(issuer: "Google", name: "a@b.c", secret: Data([1, 2, 3, 4, 5]))
        XCTAssertEqual(OTPImport.candidates(for: g, in: items).first?.id, google.id)
        XCTAssertNil(OTPImport.duplicate(of: g, in: items))

        let gh = OTPAccount(issuer: "GitHub", name: "me", secret: TOTP.base32Decode("JBSWY3DPEHPK3PXP")!)
        XCTAssertEqual(OTPImport.duplicate(of: gh, in: items)?.id, existing.id)

        let item = OTPImport.makeItem(g)
        XCTAssertEqual(item.title, "Google")
        XCTAssertEqual(OTPImport.secret(of: item.totp.value), g.secret)
    }

    func testPhoneAccountsAreSortedIntoSavedMissingDifferentAndUnknown() {
        var google = OtherItem(kind: .website)
        google.title = "Google"; google.username = "a@b.c"
        var github = OtherItem(kind: .website)
        github.title = "GitHub"; github.username = "me"
        github.totp = SecretValue("otpauth://totp/GitHub?secret=JBSWY3DPEHPK3PXP")
        let items = [google, github]

        let same = OTPAccount(issuer: "GitHub", name: "me", secret: TOTP.base32Decode("JBSWY3DPEHPK3PXP")!)
        let rotated = OTPAccount(issuer: "GitHub", name: "me", secret: Data([9, 9, 9, 9, 9]))
        let notSaved = OTPAccount(issuer: "Google", name: "a@b.c", secret: Data([1, 2, 3, 4, 5]))
        let unknown = OTPAccount(issuer: "Dropbox", name: "x", secret: Data([5, 4, 3, 2, 1]))

        XCTAssertEqual(OTPImport.status(of: same, in: items), .saved(github.id))
        XCTAssertEqual(OTPImport.status(of: rotated, in: items), .differentCode(github.id))
        XCTAssertEqual(OTPImport.status(of: notSaved, in: items), .missing(google.id))
        XCTAssertEqual(OTPImport.status(of: unknown, in: items), .noLogin)
        XCTAssertNil(OTPImport.Status.noLogin.itemID)
        XCTAssertEqual(OTPImport.accountKey(same), OTPImport.accountKey(rotated))
        XCTAssertNotEqual(OTPImport.accountKey(same), OTPImport.accountKey(notSaved))
    }
}

final class PasswordHealthTests: XCTestCase {
    func testStrength() {
        XCTAssertEqual(PasswordStrength.evaluate("password123").level, .veryWeak)
        XCTAssertEqual(PasswordStrength.evaluate("12345678").level, .veryWeak)
        XCTAssertTrue(PasswordStrength.evaluate("Krishna@123").isWeak)
        XCTAssertTrue(PasswordStrength.evaluate("Maple@2019").isWeak)
        XCTAssertTrue(PasswordStrength.evaluate("short").isWeak)
        XCTAssertFalse(PasswordStrength.evaluate("t7#Qe!vR29-xLp4Wn").isWeak)
        XCTAssertTrue(PasswordStrength.evaluate("amazon2024!", context: ["amazon"]).isWeak)
    }

    func testReportFindsReuseWeakAndOld() {
        var c = VaultContents()
        var a = OtherItem(kind: .website); a.title = "A"; a.password = SecretValue("Same!Pass-2024xyz")
        var b = OtherItem(kind: .website); b.title = "B"; b.password = SecretValue("Same!Pass-2024xyz")
        var w = OtherItem(kind: .website); w.title = "Gmail"; w.password = SecretValue("qwerty")
        var o = OtherItem(kind: .website); o.title = "Old"; o.password = SecretValue("t7#Qe!vR29-xLp4Wn")
        o.password.changedAt = Date().addingTimeInterval(-400 * 86_400)
        c.otherItems = [a, b, w, o]
        let r = PasswordHealthReport.make(c)
        XCTAssertEqual(r.reused.count, 1)
        XCTAssertEqual(r.reused[0].count, 2)
        XCTAssertNotNil(r.weak["item:\(w.id)"])
        XCTAssertTrue(r.old.contains("item:\(o.id)"))
        XCTAssertEqual(r.needingAttention.first?.title, "Gmail", "email accounts come first")

        c.healthIgnored = ["item:\(a.id)"]
        XCTAssertTrue(PasswordHealthReport.make(c).reused.isEmpty)
    }

    func testChangePasswordKeepsOldInHistory() {
        var c = VaultContents()
        var a = OtherItem(kind: .website); a.title = "A"; a.password = SecretValue("old-one")
        c.otherItems = [a]
        c.changePassword(.item(a.id), to: "new-one")
        XCTAssertEqual(c.otherItems[0].password.value, "new-one")
        XCTAssertEqual(c.otherItems[0].password.history.first?.value, "old-one")
        XCTAssertNotNil(c.otherItems[0].password.changedAt)
    }

    func testMergeAcrossExportsAndVault() throws {
        let apple = try PasswordImporter.parse("Title,URL,Username,Password,Notes,OTPAuth\nShop,https://shop.example.com,me,pw1,,\nNews,https://news.example.com,me,newpw,,\n", existing: [])
        let chrome = try PasswordImporter.parse("name,url,username,password,note\nshop.example.com,https://www.shop.example.com/login,me,pw1,\nnews.example.com,https://news.example.com,me,oldpw,\nmail.example.com,https://mail.example.com,me,mpw,\n", existing: [])
        var saved = OtherItem(kind: .website, title: "Mail", url: "https://mail.example.com", username: "ME")
        saved.password = SecretValue("previous")
        let merged = PasswordImporter.merge([apple, chrome], existing: [saved])
        XCTAssertEqual(merged.count, 3)
        let shop = merged.first { $0.title == "Shop" }!
        XCTAssertFalse(shop.isConflict)
        XCTAssertEqual(shop.sources.count, 2)
        XCTAssertTrue(merged.first { $0.title == "News" }!.isConflict)
        let mail = merged.first { $0.url.contains("mail") }!
        XCTAssertEqual(mail.status, .update)

        var c = VaultContents()
        c.otherItems = [saved]
        let counts = c.applyImport(merged, category: "")
        XCTAssertEqual(counts.added, 2)
        XCTAssertEqual(counts.updated, 1)
        XCTAssertEqual(c.otherItems[0].password.value, "mpw")
        XCTAssertEqual(c.otherItems[0].password.history.first?.value, "previous")
    }

    func testQuickPins() throws {
        var c = VaultContents()
        c.profile.name = "Alex"
        c.profile.emails = [ContactEntry(label: "Personal", value: "a@b.c")]
        XCTAssertEqual(c.pinnedDetails.map(\.title), ["Name", "Email"])
        c.quickPins.details = ["profile.name"]
        XCTAssertEqual(c.pinnedDetails.map(\.title), ["Name"])
        let id = UUID()
        XCTAssertEqual(VaultTarget(key: VaultTarget.other(id).key), .other(id))
        let json = #"{"schemaVersion":1}"#.data(using: .utf8)!
        let old = try JSONDecoder().decode(VaultContents.self, from: json)
        XCTAssertNil(old.quickPins.details)
        XCTAssertTrue(old.healthIgnored.isEmpty)
    }
}

final class SiteTests: XCTestCase {
    func testSiteMatching() {
        XCTAssertEqual(BrowserSite.site(of: "https://accounts.google.com/signin"), "google.com")
        XCTAssertEqual(BrowserSite.site(of: "https://www.onlinesbi.sbi/"), "onlinesbi.sbi")
        XCTAssertEqual(BrowserSite.site(of: "https://netbanking.hdfcbank.co.in/x"), "hdfcbank.co.in")
        XCTAssertEqual(BrowserSite.site(of: "github.com"), "github.com")
    }
}

final class ProtectionTests: XCTestCase {
    func testFindsLockOutRisks() {
        var c = VaultContents()
        var mail = OtherItem(kind: .website, category: "Email", title: "Mail", url: "https://mail.example.com", username: "a")
        mail.password = SecretValue("x"); mail.totp = SecretValue("JBSWY3DPEHPK3PXP")
        var pay = OtherItem(kind: .website, category: "Payments", title: "Wallet", url: "https://pay.example.com", username: "a")
        pay.password = SecretValue("y")
        var blog = OtherItem(kind: .website, title: "Blog", url: "https://blog.example.org", username: "a")
        blog.password = SecretValue("z")
        c.otherItems = [mail, pay, blog]

        var kinds = ProtectionReport.make(c).issues.map { "\($0.title):\($0.kind.key)" }
        XCTAssertEqual(Set(kinds), ["Mail:codes", "Mail:recovery", "Wallet:no2fa"])   // the blog isn't important

        c.otherItems[0].backupCodes = [BackupCode(code: "11112222"), BackupCode(code: "33334444", used: true)]
        c.otherItems[0].recoveryInfo = SecretValue("+91 90000 00000")
        c.twoFactorNotes[pay.id.uuidString] = .sms
        let r = ProtectionReport.make(c)
        XCTAssertEqual(r.issues.map(\.kind), [.fewBackupCodes(1)])
        XCTAssertEqual(r.protectedCount, 2)

        c.twoFactorNotes[pay.id.uuidString] = .otherApp      // an app elsewhere: its backup codes matter too
        kinds = ProtectionReport.make(c).issues.map { "\($0.title):\($0.kind.key)" }
        XCTAssertTrue(kinds.contains("Wallet:codes"))
        XCTAssertEqual(TwoFactorLinks.page(for: "https://accounts.google.com")?.host(), "myaccount.google.com")
    }
}

final class EmergencyKitTests: XCTestCase {
    func testKitHidesSecretsUnlessAsked() {
        var c = VaultContents()
        var mail = OtherItem(kind: .website, category: "Email", title: "Mail", url: "https://mail.example.com", username: "me@example.com")
        mail.password = SecretValue("Secret-Pass-1")
        c.otherItems = [mail]
        var card = Card(); card.issuer = "Demo"; card.number = SecretValue("4111111111111111"); card.cvc = SecretValue("123")
        c.cards = [card]
        var doc = IDDocument(kind: .pan); doc.number = "ABCDE1234F"
        c.documents = [doc]

        var o = EmergencyKitOptions()
        o.includeIDNumbers = false
        var text = EmergencyKitPDF.attributed(EmergencyKit.make(c, options: o), date: Date()).string
        XCTAssertTrue(text.contains("me@example.com"))
        XCTAssertFalse(text.contains("Secret-Pass-1"))
        XCTAssertFalse(text.contains("4111111111111111"))
        XCTAssertFalse(text.contains("ABCDE1234F"))
        XCTAssertTrue(text.contains("•••• 234F"))

        o.includePasswords = true
        text = EmergencyKitPDF.attributed(EmergencyKit.make(c, options: o), date: Date()).string
        XCTAssertTrue(text.contains("Secret-Pass-1"))
        XCTAssertFalse(text.contains("4111111111111111"))   // card numbers and CVVs: never
        XCTAssertFalse(text.contains("123\n"))

        let pdf = EmergencyKitPDF.make(EmergencyKit.make(c, options: o), password: "correct horse")
        let locked = PDFDocument(data: pdf)!
        XCTAssertTrue(locked.isLocked)
        XCTAssertFalse(locked.unlock(withPassword: "wrong"))
        XCTAssertTrue(locked.unlock(withPassword: "correct horse"))
    }
}

final class PasswordExportTests: XCTestCase {
    private func contents() -> VaultContents {
        var c = VaultContents()
        var site = OtherItem(kind: .website, category: "Shopping", title: "Shop, \"Best\"", url: "shop.example.com", username: "me@example.com")
        site.password = SecretValue("p,a\"ss\nword")
        site.notes = "secret note"
        site.totp = SecretValue("JBSWY3DPEHPK3PXP")
        var app = OtherItem(kind: .app, title: "Phone App", username: "me")
        app.password = SecretValue("app-pass")
        let pin = OtherItem(kind: .pin, title: "Locker")
        var bank = Bank(); bank.name = "Demo Bank"
        var web = WebAccess(); web.loginURL = "https://netbanking.demo.bank.in/login"; web.userId = "12345"; web.password = SecretValue("bank-pass")
        bank.webAccess = [web]
        c.otherItems = [site, app, pin]
        c.banks = [bank]
        return c
    }

    func testCollectsLoginsWithPasswords() {
        let logins = PasswordExport.logins(contents())
        XCTAssertEqual(logins.count, 3)   // the PIN item has no password
        XCTAssertEqual(logins.filter(\.hasWebsite).count, 2)
        XCTAssertEqual(logins.first { $0.title == "Shop, \"Best\"" }?.url, "https://shop.example.com")
        XCTAssertTrue(logins.first { $0.title == "Shop, \"Best\"" }!.otpauth.hasPrefix("otpauth://totp/"))
        XCTAssertNotNil(TOTP(logins.first { $0.title == "Shop, \"Best\"" }!.otpauth))
    }

    func testBothFormatsRoundTrip() throws {
        let logins = PasswordExport.logins(contents()).filter(\.hasWebsite)
        for format in PasswordExport.Format.allCases {
            let csv = PasswordExport.csv(logins, format: format, notes: false, codes: false)
            let rows = CSV.parse(csv)
            XCTAssertEqual(rows.first, format == .apple ? ["Title", "URL", "Username", "Password", "Notes", "OTPAuth"]
                                                         : ["name", "url", "username", "password", "note"])
            let parsed = try PasswordImporter.parse(csv, existing: [])
            XCTAssertEqual(Set(parsed.candidates.map(\.password)), ["p,a\"ss\nword", "bank-pass"])
            XCTAssertFalse(csv.contains("secret note"))
            XCTAssertFalse(csv.contains("JBSWY3DPEHPK3PXP"))
        }
        let withExtras = PasswordExport.csv(logins, format: .apple, notes: true, codes: true)
        XCTAssertTrue(withExtras.contains("secret note"))
        XCTAssertTrue(withExtras.contains("secret=JBSWY3DPEHPK3PXP"))
    }
}

final class OTPExportTests: XCTestCase {
    private func contents() -> VaultContents {
        var c = VaultContents()
        var a = OtherItem(kind: .website, title: "Example", username: "me@example.com")
        a.totp = SecretValue("JBSWY3DPEHPK3PXP")
        var b = OtherItem(kind: .website, title: "Other")
        b.totp = SecretValue("otpauth://totp/Acme:bob?secret=GEZDGNBVGY3TQOJQ&issuer=Acme&digits=8&algorithm=SHA256")
        var slow = OtherItem(kind: .website, title: "Slow")
        slow.totp = SecretValue("otpauth://totp/Slow?secret=MFRGGZDFMZTWQ2LK&period=60")
        c.otherItems = [a, b, slow, OtherItem(kind: .website, title: "No 2FA")]
        return c
    }

    func testEntriesFillIssuerAndName() {
        let e = OTPExport.entries(contents())
        XCTAssertEqual(e.map(\.account.displayIssuer), ["Acme", "Example", "Slow"])
        XCTAssertEqual(e.first { $0.account.issuer == "Example" }?.account.name, "me@example.com")
    }

    func testGoogleTransferRoundTrips() {
        let entries = OTPExport.entries(contents())
        let links = OTPExport.migrationLinks(entries, perCode: 1)
        XCTAssertEqual(links.count, 2)   // the 60-second one is left out
        var imported: [OTPAccount] = []
        for link in links { imported += OTPImport.parse(link).accounts }
        XCTAssertEqual(Set(imported.map(\.issuer)), ["Acme", "Example"])
        let acme = imported.first { $0.issuer == "Acme" }!
        XCTAssertEqual(acme.digits, 8); XCTAssertEqual(acme.algorithm, "SHA256"); XCTAssertEqual(acme.name, "bob")
        let original = entries.first { $0.account.issuer == "Acme" }!.account
        XCTAssertEqual(acme.totp?.code(at: Date(timeIntervalSince1970: 1_000_000)), original.totp?.code(at: Date(timeIntervalSince1970: 1_000_000)))
    }

    func testLinksFileRoundTrips() {
        let text = OTPExport.linksText(OTPExport.entries(contents()))
        XCTAssertEqual(OTPImport.parse(text).accounts.count, 3)
    }
}

final class SiteIconFetcherTests: XCTestCase {
    func testBaseHrefChangesRelativeLinks() {
        let html = #"<head><base href="/system/app/build1/en-us/"><link rel="apple-touch-icon" sizes="180x180" href="../icons/touch.png"></head>"#
        let page = URL(string: "https://www.example.com/")!
        let base = SiteIconFetcher.baseHref(in: html, base: page)!
        XCTAssertEqual(SiteIconFetcher.links(in: html, base: base).first?.url.absoluteString,
                       "https://www.example.com/system/app/build1/icons/touch.png")
        XCTAssertNil(SiteIconFetcher.baseHref(in: "<head><title>x</title></head>", base: page))
    }
}

final class SiteIconFolderTests: XCTestCase {
    func testExportThenImportOnlyChangedFiles() throws {
        var c = VaultContents()
        c.otherItems = [OtherItem(kind: .website, title: "A", url: "https://a.example.com"),
                        OtherItem(kind: .website, title: "B", url: "https://b-site.org/login")]
        let png = SiteIconFetcher.normalize(DocImageIO.qrPNG("x")!, requireSquare: false)!.icon
        c.siteIcons = ["example.com": png]
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let out = try SiteIconFolder.export(c, to: dir)
        XCTAssertEqual(out.written, 1)
        XCTAssertEqual(out.missing, ["b-site.org"])
        XCTAssertTrue(try String(contentsOf: dir.appendingPathComponent("README.txt"), encoding: .utf8).contains("b-site.org.png"))

        var r = SiteIconFolder.read(dir, contents: c)
        XCTAssertTrue(r.icons.isEmpty)
        XCTAssertEqual(r.unchanged, 1)

        try DocImageIO.qrPNG("y")!.write(to: dir.appendingPathComponent("b-site.org.png"))
        try DocImageIO.qrPNG("z")!.write(to: dir.appendingPathComponent("unknown.com.png"))
        try Data("not an image".utf8).write(to: dir.appendingPathComponent("example.com.jpg"))
        r = SiteIconFolder.read(dir, contents: c)
        XCTAssertEqual(Set(r.icons.keys), ["b-site.org"])
        XCTAssertTrue(r.icons["b-site.org"]!.custom)
        XCTAssertEqual(r.unknownNames, ["unknown.com.png"])
        XCTAssertEqual(r.unreadable, ["example.com.jpg"])
    }
}

final class IntranetIconTests: XCTestCase {
    func testAddressesTakeCustomIconsButAreNeverFetched() {
        XCTAssertEqual(BrowserSite.iconSite(of: "http://150.150.1.1/login"), "150.150.1.1")
        XCTAssertEqual(BrowserSite.iconSite(of: "https://999.1.1.1/"), "")
        XCTAssertEqual(BrowserSite.iconSite(of: "http://localhost:3000"), "")
        XCTAssertTrue(BrowserSite.isAddress("150.150.1.1"))
        XCTAssertFalse(BrowserSite.isAddress("github.com"))
        var c = VaultContents()
        c.otherItems = [OtherItem(kind: .website, title: "Intranet", url: "http://150.150.1.1/")]
        XCTAssertEqual(c.iconSites.map(\.site), ["150.150.1.1"])
    }
}

final class IconSizeRuleTests: XCTestCase {
    func testSmallDownloadedIconsAreNotUsedButYoursAlwaysAre() {
        let png = Data([1, 2, 3])
        XCTAssertFalse(SiteIcon(png: png, sourcePixels: 48).isUsable)
        XCTAssertFalse(SiteIcon(png: png, sourcePixels: 255).isUsable)
        XCTAssertTrue(SiteIcon(png: png, sourcePixels: 256).isUsable)
        XCTAssertTrue(SiteIcon(png: png, custom: true, sourcePixels: 32).isUsable)
        XCTAssertFalse(SiteIcon(custom: true).isUsable)

        var c = VaultContents()
        let item = OtherItem(kind: .website, title: "Small", url: "https://small.example.com")
        c.otherItems = [item]
        c.siteIcons = ["example.com": SiteIcon(png: png, sourcePixels: 180)]
        XCTAssertNil(c.siteIcon(for: .other(item.id)))
        c.siteIcons["example.com"]?.custom = true
        XCTAssertNotNil(c.siteIcon(for: .other(item.id)))
    }
}

final class ProfileLinkTests: XCTestCase {
    func testHandlesIDsAndLinksBecomeAddresses() {
        XCTAssertEqual(ProfileLinkKind.instagram.url(for: "@someone")?.absoluteString, "https://www.instagram.com/someone/")
        XCTAssertEqual(ProfileLinkKind.x.url(for: "someone")?.absoluteString, "https://x.com/someone")
        XCTAssertEqual(ProfileLinkKind.linkedin.url(for: "someone")?.absoluteString, "https://www.linkedin.com/in/someone/")
        XCTAssertEqual(ProfileLinkKind.linkedin.url(for: "linkedin.com/in/someone")?.absoluteString, "https://linkedin.com/in/someone")
        XCTAssertEqual(ProfileLinkKind.orcid.url(for: "0000-0002-1825-0097")?.absoluteString, "https://orcid.org/0000-0002-1825-0097")
        XCTAssertEqual(ProfileLinkKind.googleScholar.url(for: "AbCdEf12345")?.absoluteString, "https://scholar.google.com/citations?user=AbCdEf12345")
        XCTAssertEqual(ProfileLinkKind.dblp.url(for: "https://dblp.org/pid/123/4567.html")?.absoluteString, "https://dblp.org/pid/123/4567.html")
        XCTAssertEqual(ProfileLinkKind.youtube.url(for: "@channel")?.absoluteString, "https://www.youtube.com/@channel")
        XCTAssertNil(ProfileLinkKind.github.url(for: "  "))
        XCTAssertEqual(ProfileLink(kind: .website, value: "https://www.example.com/").display, "example.com")
    }

    func testOldProfilesStillLoad() throws {
        let json = #"{"name":"A","emails":[],"phones":[]}"#
        let p = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(p.name, "A")
        XCTAssertTrue(p.links.isEmpty)
        var q = p
        q.links = [ProfileLink(kind: .orcid, value: "0000-0002-1825-0097")]
        let back = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(q))
        XCTAssertEqual(back.links, q.links)
    }
}

final class UsageTests: XCTestCase {
    func testCopiesAreCountedPerEntryAndField() throws {
        var c = VaultContents()
        let a = OtherItem(kind: .website, title: "A", url: "https://a.example")
        let b = OtherItem(kind: .website, title: "B", url: "https://b.example")
        c.otherItems = [a, b]
        c.recordUse(.other(a.id), field: "Password", kind: .secret)
        c.recordUse(.other(a.id), field: "Password", kind: .secret)
        c.recordUse(.other(a.id), field: "Code", kind: .code)
        c.recordUse(.other(b.id), field: "Username", kind: .detail)
        c.recordUse(.other(UUID()), field: "Password", kind: .secret)   // deleted entry: not shown

        let entries = c.entryUsage()
        XCTAssertEqual(entries.map(\.count), [3, 1])
        XCTAssertEqual(entries.first?.target, .other(a.id))
        XCTAssertEqual(entries.first?.fields.first?.name, "Password")
        XCTAssertEqual(c.usageStats(kinds: [.code]).first?.count, 1)
        XCTAssertEqual(c.usage(of: .other(a.id)).count, 3)
        XCTAssertEqual(c.dailyUses(days: 7).last?.count, 5)
        XCTAssertEqual(c.recentUses(limit: 2).first?.event.field, "Username")

        let back = try JSONDecoder().decode(VaultContents.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back.usage, c.usage)
    }

    func testKindIsInferredFromTheField() {
        XCTAssertEqual(UsageKind.infer(field: "Code", sensitive: true), .code)
        XCTAssertEqual(UsageKind.infer(field: "GitHub code", sensitive: true), .code)
        XCTAssertEqual(UsageKind.infer(field: "Backup Code", sensitive: true), .backupCode)
        XCTAssertEqual(UsageKind.infer(field: "IFSC Code", sensitive: false), .detail)
        XCTAssertEqual(UsageKind.infer(field: "Password", sensitive: true), .secret)
    }
}

final class ProfileLinksExportTests: XCTestCase {
    func testLinksBecomeABookmarkFileGroupedByKind() {
        var p = Profile()
        p.name = "Secret Name"
        p.links = [ProfileLink(kind: .github, value: "@someone"), ProfileLink(kind: .orcid, value: "0000-0002-1825-0097"),
                   ProfileLink(kind: .other, value: "https://a.example/?x=1&y=2", label: "Blog <1>")]
        let html = p.linksBookmarkFile()
        XCTAssertTrue(html.contains(">Social</H3>"))
        XCTAssertTrue(html.contains(">Research</H3>"))
        XCTAssertTrue(html.contains("HREF=\"https://github.com/someone\""))
        XCTAssertTrue(html.contains("https://orcid.org/0000-0002-1825-0097"))
        XCTAssertTrue(html.contains("x=1&amp;y=2"))
        XCTAssertTrue(html.contains("Blog &lt;1&gt;"))
        XCTAssertFalse(html.contains("Secret Name"))
    }
}

final class SVGIconTests: XCTestCase {
    let iconifyStyle = ##"<svg xmlns="http://www.w3.org/2000/svg" width="1em" height="1em" viewBox="0 0 256 250"><defs><linearGradient id="g"><stop stop-color="#f00"/><stop offset="1" stop-color="#00f"/></linearGradient></defs><path fill="url(#g)" d="M0 0h256v250H0z"/><circle cx="128" cy="125" r="60" fill="#0f0"/></svg>"##

    func testCleanerRemovesActiveContentAndSetsASize() throws {
        let evil = ##"<svg viewBox="0 0 10 10" onload="alert(1)"><script>alert(2)</script><image href="https://evil.example/x.png"/><use xlink:href="#a"/><rect style="fill:url(https://evil.example/f)" width="10" height="10"/></svg>"##
        let out = String(decoding: try XCTUnwrap(SVGIcon.sanitize(Data(evil.utf8))), as: UTF8.self)
        XCTAssertFalse(out.contains("script"))
        XCTAssertFalse(out.contains("onload"))
        XCTAssertFalse(out.contains("evil.example"))
        XCTAssertTrue(out.contains("#a"))
        XCTAssertTrue(out.contains(#"width="512" height="512""#))

        let sized = String(decoding: try XCTUnwrap(SVGIcon.sanitize(Data(iconifyStyle.utf8))), as: UTF8.self)
        XCTAssertFalse(sized.contains("1em"))
        XCTAssertTrue(sized.contains(#"width="512" height="500""#))
        XCTAssertTrue(sized.contains("url(#g)"))
        XCTAssertNil(SVGIcon.sanitize(Data("not an svg".utf8)))
    }

    func testWrappedBitmapIsImportedAsAnImage() throws {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 600, height: 600).fill()
        NSColor.blue.setFill(); NSRect(x: 150, y: 150, width: 300, height: 300).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = rep.representation(using: .png, properties: [:])!
        let padding = String(repeating: " ", count: SVGIcon.maxBytes)   // too big to be kept as an SVG
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 600"><image width="600" height="600" href="data:image/png;base64,"# + png.base64EncodedString() + #""/>"# + padding + "</svg>"
        let made = try XCTUnwrap(SiteIconFetcher.normalize(Data(svg.utf8), requireSquare: false))
        XCTAssertFalse(made.icon.isVector)
        XCTAssertEqual(made.pixels, 600)
        XCTAssertTrue(made.icon.isUsable)
    }

    func testSVGIconsKeepTheVectorAndAreAlwaysUsable() throws {
        let made = try XCTUnwrap(SiteIconFetcher.normalize(Data(iconifyStyle.utf8), requireSquare: false))
        XCTAssertTrue(made.icon.isVector)
        XCTAssertFalse(made.icon.png.isEmpty)
        XCTAssertTrue(made.icon.isUsable)
        let back = try JSONDecoder().decode(SiteIcon.self, from: JSONEncoder().encode(made.icon))
        XCTAssertEqual(back.svg, made.icon.svg)
    }

    func testFolderImportAndExportUseSVGFiles() throws {
        var c = VaultContents()
        c.otherItems = [OtherItem(kind: .website, title: "Example", url: "https://example.com")]
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(iconifyStyle.utf8).write(to: dir.appendingPathComponent("example.com.svg"))
        let r = SiteIconFolder.read(dir, contents: c)
        let icon = try XCTUnwrap(r.icons["example.com"])
        XCTAssertTrue(icon.isVector && icon.custom)
        c.siteIcons = r.icons
        XCTAssertEqual(SiteIconFolder.read(dir, contents: c).unchanged, 1)
        let out = dir.appendingPathComponent("out")
        _ = try SiteIconFolder.export(c, to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("example.com.svg").path))
    }
}

final class NewRecordKindTests: XCTestCase {
    func testAPIKeysStayOutOfPasswordToolsButGetReminders() {
        var c = VaultContents()
        var login = OtherItem(kind: .website, title: "Shop", username: "me")
        login.password = SecretValue("hunter2")
        var key = OtherItem(kind: .apiKey, title: "AWS deploy", username: "AKIAEXAMPLE")
        key.password = SecretValue("abc123")
        let soon = Calendar.current.date(byAdding: .day, value: 10, to: Date())!
        key.replaceBy = DocDate.format(soon)
        c.otherItems = [login, key]

        XCTAssertEqual(PasswordHealthReport.make(c).entries.map(\.title), ["Shop"])
        XCTAssertEqual(PasswordExport.logins(c).count, 1)
        XCTAssertTrue(ExpiringItem.all(in: c).contains { $0.target == .other(key.id) })
        XCTAssertEqual(ItemKind.apiKey.usernameLabel, "Key ID")
        XCTAssertEqual(ItemKind.apiKey.passwordLabel, "Secret Key")
    }

    func testOlderItemsWithoutReplaceByStillOpen() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"website","title":"Old"}"#
        let item = try JSONDecoder().decode(OtherItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.replaceBy, "")
    }

    func testInsurancePremiumDueIsARenewal() {
        var policy = IDDocument(kind: .insurance)
        policy.number = "123456789"
        let due = Calendar.current.date(byAdding: .day, value: 5, to: Date())!
        policy[DocKeys.premiumDue] = DocDate.format(due)
        XCTAssertTrue(policy.validities.contains { $0.label == "Next Premium Due" })
        var c = VaultContents()
        c.documents = [policy]
        XCTAssertEqual(ExpiringItem.all(in: c).first?.what, "Next Premium Due")
        XCTAssertTrue(DocumentKind.investment.fields.contains { $0.key == "investmentType" })
    }
}
