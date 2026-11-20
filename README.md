# Asterism

A private, offline-first macOS vault (formerly Bank Vault) for bank accounts, net banking and mobile app logins, cards, and other credentials. It is unlocked with Touch ID through the Secure Enclave. Personal use; not distributed.

**See [`docs/SUMMARY.md`](docs/SUMMARY.md) for everything the app does today.** The original spec is in `Banking Vault Specifications.md` for the full spec and `docs/SECURITY.md` for the threat model and key lifecycle.

## Build & install

Requirements: Xcode 26+, XcodeGen (`brew install xcodegen`), and a Mac with Touch ID.

```sh
./build.sh            # generate project, run tests, build Release (universal), install to ~/Applications/Asterism.app
./build.sh --no-test
```

For development: `xcodegen generate && open BankVault.xcodeproj`.
Signing uses the local "Apple Development" identity (team set in `project.yml`). No provisioning profile is needed.

## Layout
```
BankVault/
  App/        app entry, root view, window privacy
  Core/       Crypto (AES-GCM, key slots, recovery key), Biometrics + Secure Enclave,
              VaultFileStore (atomic encrypted file), VaultStore (state, unlock/lock, CRUD,
              backup/restore, rotation), Support (settings, clipboard guard, auto-lock)
  Model/      Codable records (all inside the encrypted payload), in-memory search
  UI/         Setup / lock, main window, banks, cards, other items, settings
BankVaultTests/  crypto, file store, history, search tests
```

## Decisions taken (spec §15)
1. **Touch ID is mandatory for daily use.** The recovery key is only for recovery, re-enrollment and restore.
2. **Old passwords/PINs** are kept only when you turn history on for that field (clock toggle in the editor). They are kept until you delete them, per field or all at once in Settings.
3. **CVV** has an optional field. It needs Touch ID to reveal or copy. Leave it empty if you don't need it.
4. **Backups** are manual only for now.
5. **Offline, except Get Icons**, which downloads website icons only when asked. The iPhone unlock (Phase 4) is not built.

## Status
- [x] Phase 1: crypto, Secure Enclave + Touch ID, recovery key, encrypted persistence, locking
- [x] Phase 2: banks, accounts, web/mobile logins, cards, security questions, custom fields, other items, masking, reveal, secure copy, history, search, dashboard
- [~] Phase 3: encrypted backup/restore and integrity check done. Markdown importer dropped (data is entered manually). Optional later: password-protected export (Argon2id).
- [x] Passwords & PINs section (Website / App / PIN only / Other), live TOTP 2FA codes, passkey location notes
- [x] CSV import from Google/Chrome, Apple Passwords/Safari, Firefox, Edge, Bitwarden, 1Password (preview, de-dupe, offer to trash the CSV)
- [ ] Phase 4: iPhone unlock (feasibility first)

Note: storing a TOTP secret next to its password means one vault unlock gives both factors. That's convenient, but it's weaker than keeping 2FA in a separate app.
App icon source: `docs/icon-generator.swift`.
