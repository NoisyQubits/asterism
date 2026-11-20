# Asterism (formerly Bank Vault): Handoff Notes

Last updated: 2026-11-17. Read this first when picking the work back up.

## Ground rules (from the owner, still in force)

1. **Never read or open the real vault data** or any of the owner's personal files. Use demo data only (`VaultStore.demo()`, `-demo` launch flag).
2. **Ask before launching, quitting, reinstalling or reopening any app.** That includes `./build.sh`, which quits and replaces the installed app. Each install needs its own yes.
   - These are fine without asking: compiling, `build-for-testing`, and offscreen PNG renders.
3. **Don't ask the owner to paste QR text or codes into chat.** They contain personal details.
4. Before installing, check the change offscreen (see "Checking UI without launching" below).

## Current state

Everything below is built, tested (`./build.sh` exit 0) and installed at `~/Applications/Asterism.app` (universal build). Bank Vault is in the Dock.

### Features added in the latest session

| Feature | Where | Notes |
|---|---|---|
| **Documents** | `Model/Documents.swift`, `UI/DocumentViews.swift` | Aadhaar, PAN, Passport, Driving Licence, Voter ID, Student ID, Vehicle RC, Other. Each type has its own field list (see below). Images (front/back/QR/photo/signature), a Validity section and a renewals badge. |
| **QR data** | `IDDocument.qrText`, `QRDataInput`, `Model/AadhaarQR.swift` | Stores the raw scanned text and redraws the QR with CIQRCodeGenerator. If a QR *picture* is added, its text is read automatically with CIDetector. For Aadhaar, **Fill Details** fills only empty fields from the Secure QR (big decimal → gzip → fields split by 0xFF, JPEG 2000 photo) or from the old XML QR. A warning shows if the last 4 digits don't match. |
| **My Profile** | `Model/Profile.swift`, `UI/ProfileView.swift` | Name, photo, DOB (with age), sex, blood group, emails and phones (labelled), parents, nationality, address, custom fields. **ID numbers are not copied in**: they're read live from the matching documents (`profileDocument(kind)`). **Fill from Documents** fills empty fields. The copy bar has Name/Email/Phone/DOB, plus "Copy Contact Card". |
| **Menu bar Quick Access** | `UI/QuickAccess.swift` | Status item: left click opens the panel, right click opens a menu. Global hotkey ⌃⌥⌘V (Carbon). The panel is non-activating. Search, ↑/↓ to move, Return copies the main field, ⌘1–4 copy fields, ⌘O opens in the app, ⌘L locks, Esc closes. Settings has two toggles: Show in Menu Bar, and the shortcut. The app stays running after its window closes while the icon is on. |
| **Backup codes** | `Model/BackupCodes.swift`, `UI/BackupCodeViews.swift` | On Passwords & PINs items (not PIN kind). Add codes with **Paste List**, **Import File…** (.txt), or by typing one and pressing Return. The parser handles Google's two columns, Discord's `abcd-1234` and GitHub's `abcde-12345` formats, and skips headings and numbering. A new list replaces the old one, with **Undo**. Codes are hidden until Touch ID and hide again after 30 s. **Copy Next** copies the next code and ticks it used (`QuickCopy.nextBackupCode`). It is also in the ⋯ menu and in Quick Access. Shows "N of M unused", with a warning at 2 or fewer. Search for "backup codes" or "recovery codes". |
| **Password generator** | `Model/PasswordGenerator.swift`, `UI/PasswordGeneratorView.swift` | Builds passwords from your own word and number lists plus random symbols. The lists are stored encrypted in the vault (`VaultContents.generator`) and are **not hard-coded in source**. Options: how many words, numbers, symbols and extra random digits; capitals; order (words first or shuffled); separator. Strength is measured as if someone knew your lists. Available from a sidebar page, the wand button on password fields ("Use Password"), ⌘G in Quick Access, and the menu bar's "Copy New Password". Offscreen section: `gen-sheet`. |
| **Authenticator import** | `Core/OTPImport.swift`, `UI/AuthenticatorImport.swift` | Opened from Passwords & PINs → + menu → "Import Authenticator Codes…", or from Settings. Reads Google Authenticator transfer QRs (`otpauth-migration://`, decoded from protobuf; batch "N of M" is tracked), `otpauth://` links, and Aegis / 2FAS unencrypted JSON. Encrypted backups are recognised and reported. Input: live camera scan (AVFoundation + Vision), screenshots, a backup file, or paste. Each account is matched to an existing item by issuer, title or host, with a bonus for the same user name; duplicates (same secret) are unticked. Counter-based (HOTP) accounts are skipped. The rows show live codes. After import, the files used can be moved to the Trash. **Adds the camera entitlement** (`com.apple.security.device.camera`) and `NSCameraUsageDescription`. Offscreen sections: `auth-import`, `auth-review`. |
| **Password import v2** | `Core/PasswordImport.swift` (`merge`, `applyImport`), `UI/PasswordImportViews.swift` | Several CSV exports at once (Apple, Google, Chrome/Edge/Brave/Arc, Firefox, Bitwarden, 1Password). Logins with the same site + user name are merged; differing passwords become a choice (the newest dated one, else the one most sources share). Vault matches show as **Changed** (update; the old password goes to history) or **Already saved**. Firefox `timePasswordChanged` becomes `SecretValue.changedAt`. The finish screen links to Password Health. Offscreen section: `import-review`. |
| **Password Health** | `Model/PasswordHealth.swift`, `UI/PasswordHealthView.swift` | Sidebar page with a count badge. Flags reused passwords (grouped), weak ones (offline check: common list incl. Indian names and gods, word+year patterns, keyboard runs, site/user name) and old ones (`changedAt` over a year; imports from Apple/Google have unknown age). Covers item passwords and bank login and transaction passwords. Email/Apple/Google accounts come first, then banks, then payments. **Change…** opens a 3-step sheet: open `/.well-known/change-password`, use a generated password, then save (the old one goes to history with "Before password change"), followed by "Next". Entries can be ignored (`VaultContents.healthIgnored`). Offscreen section: `change-pw`. |
| **Quick Access home** | `Model/QuickPins.swift`, `UI/QuickHome.swift` | When the search box is empty, the panel shows three sections. **Basic Details**: pinned profile fields, emails, phones, address and ID numbers; ⌘1–9 copies them; Edit toggles pins; the default is name/email/phone/address/Aadhaar/PAN. **Passwords**: pinned accounts with inline User Name / Password / Code buttons; pin from any search result. **2FA Codes**: every item with a TOTP, showing a live code and countdown; click to copy. Pins are stored in `VaultContents.quickPins`. The panel is now 640×600. |
| **Website icons** | `Core/SiteIconFetcher.swift`, `Model/SiteIcons.swift`, `UI/SiteIconViews.swift` | Only on "Get Icons" (Settings → Website Icons, or the Passwords + menu). Order: the site's own square icon ≥120 px → the official App Store app icon (iTunes Search by domain; match on `sellerUrl`/bundle ID, ranked by rating count) → site icon ≥96 px → none. Without a sharp icon, website items show initials. Stored as 192 px PNGs in `VaultContents.siteIcons` keyed by site; `custom` icons (right-click, drop or paste on the detail icon) are never replaced. Uses an ephemeral session with no cookies. **The app now has `network.client`**, used only here. Google's favicon service was tried and returns tiny images, so it isn't used. Also: `.bank.in` is handled as a second-level domain. |
| **2FA & Recovery check** | `Model/AccountProtection.swift`, `UI/ProtectionViews.swift` | A filter and tile in Password Health. For important website and app items (`PasswordEntry.importance` ≤ 2), it flags: no 2FA; 2FA without backup codes, or 2 or fewer left; and email (importance 0) with no recovery info. The owner can mark the 2FA method (`VaultContents.twoFactorNotes`: SMS, other app, security key, not offered). Sheets: Turn On 2FA (opens known 2FA pages from `TwoFactorLinks`, scans the QR, saves backup codes), Backup Codes, Recovery Info. Ignoring an issue shares `healthIgnored` (ids `protect:<kind>:<uuid>`). |
| **Emergency Kit** | `Model/EmergencyKit.swift`, `Core/EmergencyKitPDF.swift`, `UI/EmergencyKitViews.swift` | Settings → Emergency Kit. A PDF for family covering a message, contacts, about me, ID documents, banks, cards (last 4 digits only, never full number, CVV or PIN) and online accounts. Options are stored in `VaultContents.emergencyKit`. Passwords, PINs and backup codes are off by default, and never shown in the on-screen preview. Exporting needs Touch ID and a PDF password of 8 or more characters (CGPDFContext encryption, 128-bit key); the export is logged. CoreText lays it out on A4. |
| **Dashboard** | `UI/MainView.swift` | A "Renewals Due" section for documents and cards expiring within 90 days or already expired. |

### Fields for each document type (`DocumentKind.fields`)

- **Aadhaar:** name, DOB, sex, address, QR.
- **PAN:** number, name, father's name, DOB, signature, QR.
- **DL:** number, issue date, valid until (non-transport/transport), name, DOB, blood group, organ donor, S/D/W of (relation stored as `key + ".type"`), address, vehicle classes (multi-choice: MCWOG, MCWG, LMV…), QR.
- **Student ID:** name, student ID, program, DOB, blood group, height (cm), ID mark, valid until, emergency contact, QR, signature.
- **Passport, Voter ID, Vehicle RC, Other:** their own sensible fields; "Other" has a free label.
- Validity keys (`DocKeys.validity`): `expiryDate`, `validityTR`, `insuranceExpiry`, `pucExpiry`. These show only in the Validity section, not in Details.
- Number checks: Aadhaar uses Verhoeff; PAN and passport have format hints.

## Still to do

1. **Browser extension: built, then removed at the owner's request (2026-11-18).** It added a way into the vault from outside the app and mostly duplicated Quick Access. Don't bring it back unless asked.
2. **Things the owner still needs to try in the real app** (also: scanning a real Google Authenticator transfer QR with the camera) (they can't be checked offscreen):
   - The menu bar panel's focus and the hotkey.
   - Popover pickers responding to clicks.
   - Fill Details with a real Aadhaar Secure QR.
   - Backup codes Paste/Import with real files.
3. Possible follow-ups (not requested): QR text for PAN and DL (format unknown, so it's only stored), and codes expiring when an account is deleted.

## Build and verify

```sh
./build.sh                      # ASK FIRST: runs the tests, builds a universal Release, quits and reinstalls the app
xcodegen generate --quiet && xcodebuild -project BankVault.xcodeproj -scheme BankVault \
  -derivedDataPath build/DerivedData build-for-testing -quiet     # compile check, launches nothing
```

- XcodeGen project, Swift 5 language mode, macOS 15 target, built with Xcode 27 RC / Swift 6.4.
- Tests live in `BankVaultTests/`: `CryptoTests`, `ImportTests`, and `DocumentTests`, which covers documents, Aadhaar QR and backup codes. Running the tests launches the Dev test host. That is fine inside build.sh, but avoid it otherwise.

### Checking UI without launching

`tools/render-harness/main.swift` draws real views into a PNG in a hidden window:

```sh
OUT=/path/to/scratch
swiftc -D DEBUG -module-name BankVault -o $OUT/render tools/render-harness/main.swift \
  $(find BankVault -name '*.swift' -not -path '*/App/*')
$OUT/render <scale> <section> out.png <width> <height> dark|light
```

- **Sections that render a single view:**
  - Editors: `edit-bank`, `edit-item`, `edit-card`, `edit-doc`, `new-doc`, `edit-student`, `edit-aadhaar`, `edit-profile`.
  - Detail pages: `doc-detail-dl`, `doc-detail-aadhaar`, `detail-mail` (backup codes).
  - Quick Access: `quick`, `quick-locked`.
  - Other: `lock`, `sidebar`, `optlist`.
- **Any other name** renders `MainView` with that `demoSection`, for example `documents`, `profile`, `dashboard`, `banks` or `otherItems`.
- Run renders **one at a time**, because they share UserDefaults.
- Model-only checks: compile `BankVault/Model/*.swift` with a file named `main.swift` that holds top-level test code.

## Pitfalls and conventions

- **Zoom:** use `zFont`, `zFrame` and `@Environment(\.uiScale)`. Native controls don't scale, so use the custom ones:
  - Buttons: `ZButtonStyle` (`.zBordered`, `.zProminent`, `.zCompact`, `.zSquare`).
  - Pickers and choices: `ZSegmented`, `PickerRow`/`ZMenuPicker` (a popover), `ZOptionList`, `SuggestionButton`, `ChipPicker`.
  - Layout: `FlowLayout`.
- **Forms** use `.formStyle(.panel)`. PanelPage forces its own toggle style, so a native checkbox lays out wrongly. Use a custom tick button instead.
- **Decoding old vaults:** new fields must use `c.decode(.key, default:)`. `VaultContents`'s `init(from:)` lives in an extension so the memberwise init stays (CryptoTests needs it).
- **Sensitive actions:**
  - Check with `store.authorizeReveal(risk:)` first.
  - Copy with `ClipboardGuard` (concealed and auto-cleared).
  - For copy buttons, use `QuickCopy`, which has an `onCopied` hook.
- On `lock()`, the image cache (`DocImageCache`) is cleared.
- Search never matches on document numbers.
- **Swift compiler crash** ("Querying VarDecl's type before type-checking parent stmt"): `if let x {` shadowed a `@State` that a closure inside it assigned to. Rename the bound variable instead (`if let note = message`).
- Sheets need a stable item. Hold it in `@State`, not a computed binding that makes a new UUID each time.

## Key files

- `BankVault/App/BankVaultApp.swift`: app entry, AppDelegate (Quick Access set-up), `WindowOpener`.
- `BankVault/Core/`: crypto, Touch ID, file store, `VaultStore` (CRUD, lock), `Support` (settings keys, clipboard), `DemoData`.
- `BankVault/Model/`: `Models` (`VaultContents`, `OtherItem.backupCodes`), `Documents`, `AadhaarQR`, `Profile`, `BackupCodes`, `Search`.
- `BankVault/UI/`: `MainView` (sidebar, dashboard, navigation), `DocumentViews`, `ProfileView`, `QuickAccess`, `BackupCodeViews`, `OtherItemViews`, `Actions` (`QuickCopy`, action bar), `Components`, `Layout`, `Zoom`, `SettingsView`.
- `docs/SECURITY.md`: threat model. `Banking Vault Specifications.md`: the original spec.
