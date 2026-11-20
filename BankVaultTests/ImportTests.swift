import XCTest
@testable import BankVault

final class ImportTests: XCTestCase {
    func testTOTPMatchesRFC6238Vectors() throws {
        // RFC 6238 Appendix B, SHA-1 secret "12345678901234567890".
        let totp = try XCTUnwrap(TOTP("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8"))
        XCTAssertEqual(totp.code(at: Date(timeIntervalSince1970: 59)), "94287082")
        XCTAssertEqual(totp.code(at: Date(timeIntervalSince1970: 1111111109)), "07081804")
        XCTAssertEqual(totp.code(at: Date(timeIntervalSince1970: 20000000000)), "65353130")
        let raw = try XCTUnwrap(TOTP("gezd gnbv gy3t qojq gezd gnbv gy3t qojq"))
        XCTAssertEqual(raw.code(at: Date(timeIntervalSince1970: 59)), "287082")
        XCTAssertNil(TOTP("not a secret!"))
    }

    func testCSVQuotingAndNewlines() {
        let rows = CSV.parse("\u{FEFF}a,b,c\r\n\"x, y\",\"he said \"\"hi\"\"\",\"line1\nline2\"\n\n1,2,3")
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[1], ["x, y", "he said \"hi\"", "line1\nline2"])
        XCTAssertEqual(rows[2], ["1", "2", "3"])
    }

    func testGoogleExport() throws {
        let csv = """
        name,url,username,password,note
        accounts.google.com,https://accounts.google.com/signin,me@gmail.com,p@ss,
        ,android://abc123==@com.dreamplug.androidapp/,9999999999,1234,
        Amazon,https://www.amazon.in/,me@x.com,"pa,ss",gift card note
        """
        let r = try PasswordImporter.parse(csv, existing: [])
        XCTAssertEqual(r.source, "Google Password Manager / Chrome")
        XCTAssertEqual(r.candidates.count, 3)
        XCTAssertEqual(r.candidates[1].kind, .app)
        XCTAssertEqual(r.candidates[1].title, "Androidapp")
        XCTAssertEqual(r.candidates[2].password, "pa,ss")
        XCTAssertEqual(r.candidates[2].kind, .website)
    }

    func testAppleExportWithOTPAndDuplicates() throws {
        let csv = """
        Title,URL,Username,Password,Notes,OTPAuth
        GitHub,https://github.com/,dev,secret,,otpauth://totp/GitHub:dev?secret=JBSWY3DPEHPK3PXP
        GitHub,https://github.com/,dev,secret,,
        """
        var existing = OtherItem(kind: .website, title: "Old", url: "https://github.com", username: "dev")
        existing.password = SecretValue("other")
        let r = try PasswordImporter.parse(csv, existing: [existing])
        XCTAssertEqual(r.source, "Apple Passwords")
        XCTAssertFalse(r.candidates[0].isDuplicate)
        XCTAssertTrue(r.candidates[1].isDuplicate)       // duplicate within the file
        XCTAssertFalse(r.candidates[1].selected)
        XCTAssertNotNil(TOTP(r.candidates[0].totp))
    }

    func testBitwardenSkipsNonLogins() throws {
        let csv = """
        folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp
        ,,login,Site,,,,https://site.com,u,p,
        ,,note,Secure note,text,,,,,,
        """
        let r = try PasswordImporter.parse(csv, existing: [])
        XCTAssertEqual(r.source, "Bitwarden")
        XCTAssertEqual(r.candidates.count, 1)
        XCTAssertEqual(r.skippedRows, 1)
    }

    func testRejectsUnknownCSV() {
        XCTAssertThrowsError(try PasswordImporter.parse("a,b\n1,2", existing: []))
    }

    /// Vaults written by v0.1 have no kind/totp/passkey/tags on items. They must still decode.
    func testLegacyItemDecodes() throws {
        let legacy = """
        {"id":"\(UUID().uuidString)","category":"Gov","title":"DigiLocker","url":"","username":"u",
         "password":{"value":"p","keepHistory":false,"history":[]},
         "pin":{"value":"1234","keepHistory":false,"history":[]},
         "recoveryInfo":{"value":"","keepHistory":false,"history":[]},
         "notes":"","customFields":[],"createdAt":0,"updatedAt":0}
        """
        let item = try JSONDecoder().decode(OtherItem.self, from: Data(legacy.utf8))
        XCTAssertEqual(item.kind, .other)
        XCTAssertEqual(item.pin.value, "1234")
        XCTAssertTrue(item.totp.value.isEmpty)
        XCTAssertTrue(item.passkeyLocation.isEmpty)
    }
}
