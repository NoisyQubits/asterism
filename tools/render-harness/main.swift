// Offscreen renderer: draws real app views into PNGs without showing any window.
import AppKit
import SwiftUI

let args = CommandLine.arguments
let scale = Double(args[1])!
let section = args[2]
let out = args[3]
let width = CGFloat(Double(args.count > 4 ? args[4] : "1000")!)
let height = CGFloat(Double(args.count > 5 ? args[5] : "640")!)
let dark = args.count > 6 ? args[6] == "dark" : true

UserDefaults.standard.set(scale, forKey: SettingsKey.uiScale)
UserDefaults.standard.set(section, forKey: "demoSection")
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

MainActor.assumeIsolated {
    let store = VaultStore.demo()
    let root = Group {
        if section == "edit-bank" {
            BankEditorView(original: store.contents.banks[0], isNew: false) { _ in }
        } else if section == "edit-item" {
            OtherItemEditorView(original: store.contents.otherItems.first { $0.kind == .website } ?? store.contents.otherItems[0], isNew: false) { _ in }
        } else if section == "edit-card" {
            CardEditorView(original: store.contents.cards[0], isNew: false) { _ in }
        } else if section == "edit-doc" {
            DocumentEditorView(original: store.contents.documents[2], isNew: false) { _ in }
        } else if section == "new-doc" {
            DocumentEditorView(original: IDDocument(kind: .other), isNew: true) { _ in }
        } else if section == "edit-student" {
            DocumentEditorView(original: store.contents.documents[3], isNew: false) { _ in }
        } else if section == "doc-detail-dl" {
            DocumentDetailView(doc: store.contents.documents[2], onEdit: {}).environmentObject(NavigationModel())
        } else if section == "doc-detail-aadhaar" {
            DocumentDetailView(doc: store.contents.documents[0], onEdit: {}).environmentObject(NavigationModel())
        } else if section == "quick" {
            QuickAccessView().environmentObject(QuickAccessController.shared).background(.regularMaterial)
        } else if section == "quick-locked" {
            QuickAccessView().environmentObject(QuickAccessController.shared).background(.regularMaterial).onAppear { store.lock() }
        } else if section == "edit-aadhaar" {
            DocumentEditorView(original: { var d = IDDocument(kind: .aadhaar); d.qrText = #"<PrintLetterBarcodeData uid="234123412346" name="Alex Doe" gender="M" co="S/O Sam Doe" house="12" street="Demo Street" vtc="Ahmedabad" state="Gujarat" pc="380009" dob="14/03/1998"/>"#; return d }(), isNew: false) { _ in }
        } else if section == "edit-profile" {
            ProfileEditorView(original: store.contents.profile) { _ in }
        } else if section == "detail-mail" {
            OtherItemDetailView(item: store.contents.otherItems.first { !$0.backupCodes.isEmpty }!, onEdit: {}).environmentObject(NavigationModel())
        } else if section == "gen-sheet" {
            PasswordGeneratorView(onUse: { _ in }, onCancel: {})
        } else if section == "auth-import" {
            AuthenticatorImportSheet()
        } else if section == "auth-review" {
            AuthenticatorImportSheet(initialText: "otpauth://totp/Example:alex@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example otpauth://totp/GitHub:alexdoe?secret=GEZDGNBVGY3TQOJQ&issuer=GitHub otpauth://totp/Discord:alex?secret=MFRGGZDFMZTWQ2LK&issuer=Discord otpauth://totp/Amazon:alex@example.com?secret=KRSXG5CTMVRXEZLU&issuer=Amazon")
        } else if section == "auth-check" {
            // Demo accounts covering every status: saved, different code, missing, no login, listed twice.
            AuthenticatorImportSheet(initialText: "otpauth://totp/Example%20Mail:alex@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example%20Mail otpauth://totp/Social:alexdoe?secret=KRSXG5CTMVRXEZLU&issuer=Social otpauth://totp/Shopping:alex@example.com?secret=MZXW6YTBOI======&issuer=Shopping otpauth://totp/Dropbox:alex?secret=ONSWG4TFOQ======&issuer=Dropbox otpauth://totp/Dropbox:alex?secret=NBSWY3DP&issuer=Dropbox")
        } else if section == "edit-apikey" || section == "detail-apikey" {
            let key: OtherItem = {
                var k = OtherItem(kind: .apiKey, category: "Work", title: "AWS deploy key", url: "https://console.aws.amazon.com", username: "AKIAIOSFODNN7EXAMPLE")
                k.password = SecretValue("wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
                k.replaceBy = DocDate.format(Calendar.current.date(byAdding: .day, value: 12, to: Date())!)
                return k
            }()
            if section == "edit-apikey" {
                OtherItemEditorView(original: key, isNew: false) { _ in }
            } else {
                OtherItemDetailView(item: key, onEdit: {}).environmentObject(NavigationModel())
            }
        } else if section == "doc-insurance" || section == "edit-insurance" {
            let policy: IDDocument = {
                var d = IDDocument(kind: .insurance)
                d.number = "912345678"
                for (k, v) in ["policyType": "Health", "insurer": "Example Health Insurance", "plan": "Family Floater",
                               "name": "Alex Doe", "insured": "Self, spouse", "nominee": "Sam Doe", "cover": "10,00,000",
                               "premium": "18,400", "frequency": "Yearly", "tpa": "Example TPA", "memberID": "EX-12345"] { d[k] = v }
                d[DocKeys.premiumDue] = DocDate.format(Calendar.current.date(byAdding: .day, value: 20, to: Date())!)
                return d
            }()
            if section == "doc-insurance" {
                DocumentDetailView(doc: policy, onEdit: {}).environmentObject(NavigationModel())
            } else {
                DocumentEditorView(original: policy, isNew: false) { _ in }
            }
        } else if section == "change-pw" {
            ChangePasswordSheet(entry: PasswordHealthReport.make(store.contents).needingAttention[0]) { _ in }
        } else if section == "kit" {
            EmergencyKitSheet()
        } else if section == "export" {
            PasswordExportSheet()
        } else if section == "profile" {
            ProfileView()
        } else if section == "usage" {
            AllUsageSheet()
        } else if section == "dashboard" {
            DashboardView()
        } else if section == "icons" {
            SiteIconManagerSheet()
        } else if section == "otp-export" {
            OTPExportSheet(previewUnlocked: true)
        } else if section == "protect" {
            ScrollView { ProtectionList(issues: ProtectionReport.make(store.contents).issues, ignored: []).padding(20) }
                .environmentObject(NavigationModel())
        } else if section == "setup-2fa" {
            TwoFactorSetupSheet(itemID: ProtectionReport.make(store.contents).issues.first { $0.kind == .noTwoFactor }!.itemID)
        } else if section == "import-review" {
            PasswordImportSheet(previewFiles: [
                ("Passwords.csv", "Title,URL,Username,Password,Notes,OTPAuth\nShop,https://shop.example.com,alex@example.com,Maple@2019,,\nNews,https://news.example.com,alex,N3ws!Reader-2024,,\nForum,https://forum.example.org,alex,Forum#Better99,,\nBank Portal,https://portal.examplebank.com,alex99,Krishna@123,,"),
                ("Chrome Passwords.csv", "name,url,username,password,note\nnews.example.com,https://news.example.com,alex,OldNews1,\nshop.example.com,https://shop.example.com,alex@example.com,Maple@2019,\nmusic.example.com,https://music.example.com,alex,Maple@2019,"),
            ]).environmentObject(NavigationModel())
        } else if section == "optlist" {
            ZOptionList(options: [("", "None")] + Card.networks.map { ($0, $0) }, selection: "Visa") { _ in }
                .background(.regularMaterial)
        } else if section == "lock" {
            LockView()
        } else if section == "sidebar" {
            SidebarProbe()
        } else if section == "exp" {
            NavigationSplitView { List { Text("side") } } detail: { Exp() }
        } else { MainView() }
    }.environmentObject(store).modifier(ZoomRoot())
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                     styleMask: [.titled, .fullSizeContentView, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
    w.titlebarAppearsTransparent = true
    w.contentView = NSHostingView(rootView: root)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
        let v = w.contentView!.superview ?? w.contentView!
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
        exit(0)
    }
}
app.run()

struct Exp: View {
    @State var v = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack { Button("Default btn") {}; Button("Font btn") {}.font(.system(size: 26)); Button("Prominent") {}.buttonStyle(.borderedProminent).font(.system(size: 26)) }
            HStack { Picker("", selection: $v) { Text("Menu one").tag(1); Text("Two").tag(2) }.labelsHidden().fixedSize()
                     Picker("", selection: $v) { Text("Menu font").tag(1); Text("Two").tag(2) }.labelsHidden().fixedSize().font(.system(size: 26)) }
            Picker("", selection: $v) { Text("Seg one").tag(1); Text("Two").tag(2) }.pickerStyle(.segmented).labelsHidden().font(.system(size: 26))
            Menu { Picker("", selection: $v) { Text("One").tag(1); Text("Two").tag(2) }.pickerStyle(.inline).labelsHidden() } label: { HStack { Text("Custom menu").font(.system(size: 26)); Image(systemName: "chevron.up.chevron.down") } }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            Toggle("Switch", isOn: .constant(true)).toggleStyle(.switch).font(.system(size: 26))
        }.padding(30).controlSize(.extraLarge)
    }
}

struct SidebarProbe: View {
    @State var sel: SidebarSection? = .dashboard
    @Environment(\.uiScale) private var zoom
    var body: some View {
        List(selection: $sel) {
            ForEach(SidebarSection.allCases) { section in
                HStack(spacing: 9 * zoom) {
                    IconTile(symbol: section.icon, color: section.color, size: 20)
                    Text(section.title).zFont(.body).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("3").zFont(.callout, monospacedDigit: true).foregroundStyle(.secondary)
                }.padding(.vertical, 2 * zoom).tag(section)
            }
        }.listStyle(.sidebar).zFont(.body).frame(width: 230 * zoom)
    }
}
