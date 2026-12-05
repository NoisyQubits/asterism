<p align="center">
  <img src="BankVault/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" width="160" alt="Asterism app icon">
</p>

<h1 align="center">Asterism</h1>

<p align="center">
  <b>Your banks, cards, passwords and IDs in one vault that never leaves your Mac.</b><br>
  Unlocked with Touch ID. Encrypted with a key that lives in the Secure Enclave. No account, no cloud, no sync.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-black?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white">
  <img alt="Encryption" src="https://img.shields.io/badge/encryption-AES--256--GCM-2f6fdf">
  <img alt="Dependencies" src="https://img.shields.io/badge/dependencies-none-1b7f4b">
  <img alt="Network" src="https://img.shields.io/badge/network-off%20by%20default-5f6368">
</p>

---

## Why Asterism

Most password managers want an account, a subscription and your data on their servers. Asterism takes the other route:

- **Offline-first.** Everything lives in one encrypted file on your Mac. Nothing is uploaded, ever.
- **Touch ID, for real.** The vault key is protected by the Secure Enclave. Add a new fingerprint and the key is invalidated, so only your recovery key gets you back in.
- **Built for how you actually bank.** Customer IDs, IFSC codes, net-banking and transaction passwords, mobile app PINs, cards and security questions. Not just website logins.
- **Zero dependencies.** Pure Swift and Apple frameworks. Nothing third-party to trust.

## Features

### 🔐 Vault and security
- Touch ID unlock through the Secure Enclave, with a recovery key for emergencies and restores.
- AES-256-GCM encryption, atomic saves, encrypted backups and an integrity check.
- Auto-lock on a timer, on sleep, on screen lock and on user switch.
- A Touch ID re-check before revealing or copying the most sensitive fields.
- Copied secrets are concealed from clipboard history and cleared after 20 seconds.
- The window can be hidden from screenshots and screen sharing.

### 🏦 Everything in one place
- **Banks:** accounts, net banking, transaction passwords, mobile app PINs, security questions and custom fields.
- **Cards:** debit and credit cards with number, expiry, CVV and PIN, plus renewal reminders.
- **API keys:** AWS keys, GitHub tokens and SSH keys, with a *Replace By* reminder.
- **Insurance & investments:** LIC and health policies with premium due dates, plus EPF, PPF, NPS, demat, mutual funds and FDs.
- **Passwords & PINs:** websites, apps and PIN-only items with live **2FA codes**, passkey notes and backup codes. **Copy Next** copies the next unused code and marks it used.
- **Documents:** Aadhaar (including Secure QR decoding), PAN, Passport, Driving Licence, Voter ID, Student ID, Vehicle RC and more, with images and validity dates.
- **Profile:** your details, plus social and research links (GitHub, LinkedIn, ORCID, Google Scholar, OpenReview…), which you can export as a bookmarks file.

### 🎨 Your look
Light, Dark or follow the system, with your choice of accent colour across every window.

### ⚡️ Quick Access
Press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>V</kbd> anywhere to open a menu-bar panel. Search, copy and grab a live 2FA code without leaving the app you're in.

### 📊 Dashboard
Weekly activity, most-used entries, recent copies, renewals due and a security overview. Asterism records *what* you copied and *when*, never the value, and keeps that record encrypted too. You can switch tracking off.

### 🩺 Password health
Asterism flags reused, weak and old passwords, then walks you through changing them. It also checks that your important accounts have 2FA and recovery set up. Its password generator builds passwords from your own word and number lists.

### 🔁 Move in, move out
- **Import passwords** from Apple Passwords, Chrome, Google, Edge, Firefox, Bitwarden and 1Password, with a preview and de-duplication.
- **Import 2FA** from Google Authenticator transfer QR codes, `otpauth://` links, Aegis and 2FAS, or a camera scan. Before you wipe your phone, it shows which codes are already saved, which are missing and which differ.
- **Export** to Apple Passwords or Chrome CSV, or to authenticator QR codes, behind Touch ID.
- **Emergency Kit:** a password-protected PDF for family. Secrets are left out by default.

### 🖼️ Website icons, done right
Crisp **SVG icons** where available; otherwise only images of at least 256 px are used, and smaller ones show initials. **Get Icons** asks only the website itself: no third-party icon services and no cookies. You can set your own icon for any site, including intranet IP addresses. A curated set of [site icons](assets/site-icons) is included.

## Install

**You need:** a Mac with Touch ID running macOS 15 or later, Xcode 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

After installing or updating Xcode, finish its setup once (otherwise SwiftUI's macros fail to load and every `@State` reports *"swift-plugin-server produced malformed response"*):

```sh
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
```

### Via Homebrew (recommended)

```sh
brew tap NoisyQubits/noisyqubits
brew install --HEAD asterism
```

### From source

```sh
brew install xcodegen
git clone git@github.com:NoisyQubits/asterism.git
cd asterism
./build.sh
```

`build.sh` generates the project, runs the tests, builds a universal Release build and installs it to `~/Applications/Asterism.app`. Use `./build.sh --no-test` to skip the tests.

> **Signing:** if this Mac has an *Apple Development* certificate for the `DEVELOPMENT_TEAM` in `project.yml`, `build.sh` signs with it; otherwise it signs ad hoc, which runs on the Mac that built it. To sign with your own certificate, set your team ID in `project.yml`.
>
> Build products go to `~/Library/Developer/Xcode/DerivedData/Asterism-build`, not the repo, so the build also works when the checkout is in `~/Desktop` or `~/Documents`.

## First launch

1. Open **Asterism** and create your vault.
2. **Write down your recovery key** and store it somewhere safe and offline. It is the only way back in if Touch ID changes or you restore on a new Mac.
3. Add your banks and cards, or import your passwords from a browser export.
4. Delete the exported CSV afterwards. Asterism offers to move it to the Trash for you.

## Privacy and security

| | |
|---|---|
| **Where your data lives** | One AES-256-GCM encrypted file inside the app's sandbox container. |
| **Who can open it** | Touch ID on this Mac (Secure Enclave key), or your recovery key. |
| **What goes over the network** | Nothing, except website addresses when *you* click **Get Icons**. |
| **What's tracked** | Nothing leaves the Mac. The optional usage log stores entry names and times, never secret values, inside the encrypted vault. |

The full threat model, including what Asterism does **not** protect against, is in [`docs/SECURITY.md`](docs/SECURITY.md).

> **A note on 2FA:** keeping a TOTP secret next to its password means a single unlock gives both factors. It's convenient, but weaker than keeping 2FA in a separate app. You decide per account.

## Roadmap

- [x] Encrypted vault with Touch ID, Secure Enclave and a recovery key
- [x] Banks, cards, passwords, documents and profile
- [x] 2FA codes, backup codes, Quick Access and the dashboard
- [x] Import and export for passwords and authenticators
- [x] Password health and the Emergency Kit
- [x] SVG website icons
- [ ] Password-protected portable export (Argon2id)
- [ ] Unlock with iPhone

## For developers

```
BankVault/        app sources (App, Core, Model, UI); the target is still named BankVault
BankVaultTests/   crypto, import/export, documents, icons, profile and usage tests
tools/            offscreen UI renderer, password, bookmark and contacts cleanup helpers
docs/             SUMMARY (every feature), SECURITY (threat model), HANDOFF (conventions)
assets/           bundled website icons
```

- Run `xcodegen generate && open BankVault.xcodeproj` to work in Xcode.
- Start with [`docs/SUMMARY.md`](docs/SUMMARY.md) for a tour of the codebase and its conventions.
- The app icon is generated by [`docs/icon-generator.swift`](docs/icon-generator.swift).

The bundle ID, scheme and module stay `BankVault` so that existing vaults and Keychain keys keep working. Only user-facing text says *Asterism*.

---

<p align="center"><sub>Made for one Mac and one person. Your secrets, kept where they belong.</sub></p>
