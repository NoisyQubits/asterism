#if DEBUG
import AppKit
import CoreImage
import Foundation

/// Debug-only: launch with `-demo` to open a throwaway in-memory vault filled with fake data
/// (used for UI screenshots). Never touches the real vault file. Compiled out of Release builds.
extension VaultStore {
    static func demo() -> VaultStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BankVaultDemo-\(UUID().uuidString)")
        let store = VaultStore(files: VaultFileStore(directory: dir))
        store.startDemo(with: DemoData.contents)
        return store
    }
}

enum DemoData {
    static func qr(_ text: String) -> DocImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return DocImageIO.encode(image, slot: .qr).map { DocImage(slot: .qr, data: $0) }
    }

    static var contents: VaultContents {
        var c = VaultContents()
        var north = Bank(name: "Northwind Bank", nickname: "Salary", tags: ["salary", "primary"])
        north.accounts = [BankAccount(accountType: "Savings", holder: "Alex Doe", accountNumber: "501000123456789",
                                      customerId: "88776655", branch: "MG Road", ifsc: "NWBK0000123",
                                      registeredMobile: "+91 90000 00000", registeredEmail: "alex@example.com")]
        north.webAccess = [WebAccess(label: "Net Banking", loginURL: "https://netbanking.example.com", userId: "alexdoe",
                                     password: SecretValue("demo-pass", keepHistory: true),
                                     transactionPassword: SecretValue("demo-txn"))]
        north.webAccess[0].password.history = [SecretHistoryEntry(value: "old-pass")]
        north.mobileApps = [MobileAccess(appName: "Northwind Mobile", loginId: "alexdoe",
                                         loginPin: SecretValue("1234"), transactionPin: SecretValue("5678"))]
        north.securityQuestions = [SecurityQuestion(question: "First school?", answer: SecretValue("Demo School"))]
        let contoso = Bank(name: "Contoso Bank", accounts: [BankAccount(accountType: "Current", accountNumber: "002233445566")])
        let fabrikam = Bank(name: "Fabrikam Co-op", nickname: "Joint")
        c.banks = [north, contoso, fabrikam]
        c.cards = [
            Card(kind: .debit, bankId: north.id, issuer: "Northwind Bank", nickname: "Northwind Debit", network: "Visa",
                 holder: "Alex Doe", number: SecretValue("4111111111111111"), expiryMonth: 8, expiryYear: 2029,
                 cvc: SecretValue("123"), pin: SecretValue("4321")),
            Card(kind: .credit, bankId: contoso.id, issuer: "Contoso Bank", nickname: "Contoso Travel", network: "Mastercard",
                 holder: "Alex Doe", number: SecretValue("5555555555554444"), expiryMonth: 2, expiryYear: 2028,
                 cvc: SecretValue("456"), billingCycle: "Statement 5th, due 25th"),
            Card(kind: .credit, issuer: "Fabrikam", nickname: "Fabrikam Rewards", network: "RuPay",
                 holder: "Alex Doe", number: SecretValue("6521000000001234")),
        ]
        var digi = OtherItem(kind: .app, category: "Government", title: "DigiLocker", username: "+91 90000 00000")
        digi.pin = SecretValue("123456")
        var mail = OtherItem(kind: .website, category: "Email", title: "Example Mail", url: "https://mail.example.com", username: "alex@example.com")
        mail.password = SecretValue("demo")
        mail.totp = SecretValue("JBSWY3DPEHPK3PXP")
        mail.passkeyLocation = "Apple Passwords"
        mail.backupCodes = ["1234 5678", "2345 6789", "3456 7890", "4567 8901", "5678 9012", "6789 0123"].map { BackupCode(code: $0) }
        mail.backupCodes[0].used = true; mail.backupCodes[1].used = true
        var cred = OtherItem(kind: .app, category: "Finance", title: "Payments App", username: "+91 90000 00000")
        cred.pin = SecretValue("2580")
        var sim = OtherItem(kind: .pin, title: "SIM Card")
        sim.pin = SecretValue("0000")
        var shop = OtherItem(kind: .website, category: "Shopping", title: "Shopping Site", url: "https://shop.example.com", username: "alex@example.com")
        shop.password = SecretValue("Maple@2019")
        var social = OtherItem(kind: .website, category: "Social", title: "Social Network", url: "https://social.example.com", username: "alexdoe")
        social.password = SecretValue("Maple@2019")
        var forum = OtherItem(kind: .website, title: "Old Forum", url: "https://forum.example.org", username: "alex")
        forum.password = SecretValue("password123")
        var video = OtherItem(kind: .website, category: "Entertainment", title: "Video Streaming", url: "https://video.example.com", username: "alex@example.com")
        video.password = SecretValue("t7#Qe!vR29-xLp4Wn")
        video.password.changedAt = Calendar.current.date(byAdding: .year, value: -3, to: Date())
        mail.password.changedAt = Calendar.current.date(byAdding: .year, value: -2, to: Date())
        var pay = OtherItem(kind: .website, category: "Payments", title: "Payments Wallet", url: "https://pay.example.com", username: "+91 90000 00000")
        pay.password = SecretValue("Wallet#Secure-8812")
        c.otherItems = [digi, mail, cred, sim, shop, social, forum, video, pay]
        social.totp = SecretValue("GEZDGNBVGY3TQOJQ")
        video.totp = SecretValue("MFRGGZDFMZTWQ2LK")
        c.otherItems[5] = social
        c.otherItems[7] = video
        c.quickPins.accounts = [VaultTarget.other(mail.id).key, VaultTarget.other(shop.id).key]
        var aadhaar = IDDocument(kind: .aadhaar)
        aadhaar.number = "234123412346"
        aadhaar["name"] = "Alex Doe"; aadhaar["dob"] = "14/03/1998"; aadhaar["sex"] = "Male"
        aadhaar["address"] = "12 Demo Street, Navrangpura\nAhmedabad, Gujarat 380009"
        aadhaar.images = [DemoData.qr("demo-aadhaar")].compactMap { $0 }
        var pan = IDDocument(kind: .pan)
        pan.number = "ABCDE1234F"
        pan["name"] = "Alex Doe"; pan["fatherName"] = "Sam Doe"; pan["dob"] = "14/03/1998"
        var dl = IDDocument(kind: .drivingLicence)
        dl.number = "GJ01 20190012345"
        dl["name"] = "Alex Doe"; dl["dob"] = "14/03/1998"; dl["bloodGroup"] = "B+"; dl["organDonor"] = "Yes"
        dl["relation.type"] = "Son of"; dl["relation"] = "Sam Doe"
        dl["issueDate"] = "02/05/2019"; dl[DocKeys.expiry] = "13/03/2038"; dl["validityTR"] = DocDate.format(Date().addingTimeInterval(86400 * 40))
        dl["vehicleClasses"] = "MCWG,LMV"
        var student = IDDocument(kind: .studentID)
        student.number = "202412345"
        student["name"] = "Alex Doe"; student["program"] = "MTech ICT Software Systems"; student["institute"] = "Demo Institute of Technology"
        student["bloodGroup"] = "B+"; student["height"] = "175"; student[DocKeys.expiry] = "31/07/2026"
        var passport = IDDocument(kind: .passport)
        passport.number = "Z1234567"
        passport["surname"] = "Doe"; passport["givenNames"] = "Alex"; passport[DocKeys.expiry] = "01/02/2033"
        c.documents = [aadhaar, pan, dl, student, passport]
        var me = Profile()
        me.name = "Alex Doe"; me.dob = "14/03/1998"; me.sex = "Male"; me.bloodGroup = "B+"
        me.emails = [ContactEntry(label: "Personal", value: "alex@example.com"), ContactEntry(label: "College", value: "alex@demo.edu")]
        me.phones = [ContactEntry(label: "Mobile", value: "+91 90000 00000")]
        me.fatherName = "Sam Doe"; me.nationality = "Indian"
        me.address = aadhaar["address"]
        me.links = [ProfileLink(kind: .instagram, value: "@alexdoe"), ProfileLink(kind: .linkedin, value: "alexdoe"),
                    ProfileLink(kind: .orcid, value: "0000-0002-1825-0097"),
                    ProfileLink(kind: .googleScholar, value: "https://scholar.google.com/citations?user=AbCdEf12345")]
        c.profile = me
        // A month of copies, so the dashboard has something to show.
        var rng = SystemRandomNumberGenerator()
        let picks: [(VaultTarget, String, UsageKind, Int)] =
            c.otherItems.prefix(5).enumerated().flatMap { i, item -> [(VaultTarget, String, UsageKind, Int)] in
                [(.other(item.id), "Password", .secret, 12 - i * 2), (.other(item.id), "Username", .detail, 6 - i),
                 (.other(item.id), "Code", .code, i == 0 || i == 2 ? 9 - i : 0)]
            } + c.banks.prefix(2).map { (.bank($0.id), "Account No.", .detail, 4) }
        for (t, f, k, n) in picks where n > 0 {
            for _ in 0..<n {
                c.recordUse(t, field: f, kind: k, at: Date().addingTimeInterval(-Double.random(in: 0...(30 * 86_400), using: &rng)))
            }
        }
        c.usage.sort { $0.at < $1.at }
        var gen = PasswordRecipe()
        gen.words = ["Maple", "Orbit", "River", "Cobalt", "Tiger", "Nova"]
        gen.numbers = ["2024", "0707", "1990", "42"]
        c.generator = gen
        c.log("Demo vault")
        return c
    }
}
#endif
