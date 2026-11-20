# Private Banking Vault — macOS Application Specification

**Status:** Implementation specification  
**Target:** Native macOS application, local-first, single user  
**Primary stack:** Swift, SwiftUI, Security.framework, LocalAuthentication, CryptoKit, SQLite  
**Purpose:** Securely organize personal bank accounts, online banking access, mobile app credentials, cards, and non-bank credentials.

## 1. Product goals

Build a private, offline-capable desktop vault for personal financial account records. The vault must be encrypted at rest and locked by default. It should offer fast structured entry, editing, retrieval, searching, and secure copying of records without requiring a vendor account or remote server.

**Non-goals for v1:** automatic bank login, scraping, money transfers, bank API connectivity, cloud sync, browser autofill, and multi-user collaboration.

## 2. Platforms and deployment

- Native SwiftUI macOS app, with supported macOS versions chosen according to required Apple APIs.
- Universal binary for Apple Silicon and Intel where supported.
- Signed and notarized distribution; hardened runtime and minimum entitlements.
- No analytics, advertising SDKs, telemetry, or third-party credential services.
- No internet permission or networking code for normal operation. Any future cross-device flow must be explicitly documented and consented to.

## 3. Unlock and authentication

### 3.1 Primary: Touch ID on Mac

- Use `LocalAuthentication` and `Security.framework` to gate access to a Keychain-protected key-wrapping key.
- Enforce biometric enrollment binding where feasible (`biometryCurrentSet`) so adding/removing fingerprints invalidates that protection and requires an explicitly designed recovery flow.
- Do **not** equate successful biometric UI display with possession of a decryption key; cryptographic key access must be tied to the authentication result.
- If Touch ID is unavailable, show a locked state and explain recovery options; do not silently downgrade to the Mac account password.

### 3.2 Optional: iPhone-based unlock

- **Do not assume a nearby iPhone or Apple Watch unlock feature is a passkey.**
- Investigate supported Apple cross-device passkey authentication using platform-supported FIDO2/WebAuthn flows. Such flows may require a relying party, browser-mediated ceremony, or network connectivity and therefore may conflict with the offline-only requirement.
- For a strictly local solution, an optional native iPhone companion may approve a challenge over a securely authenticated local transport. This is **not** to be marketed as a passkey unless it actually uses the passkey standard.
- Companion design: pair devices with explicit user confirmation and pinned public keys; use fresh challenge-response signatures, replay protection, proximity-limited transport as a convenience signal only, and require iPhone biometric/user verification for each unlock.
- iPhone approval must authorize release or unwrap of the vault key through a documented cryptographic protocol; a plain `approved=true` message must not bypass encryption.
- Require a threat-model review and security testing before shipping the iPhone unlock option. Ship v1 with Touch ID only if the companion flow cannot be implemented robustly.

### 3.3 Locking behavior

- Start locked after app launch or system restart.
- Lock immediately on user action, system screen lock, session switch, and sleep; lock on configurable inactivity (default 2 minutes; options 30 seconds, 1, 2, 5 minutes).
- Re-authenticate when returning to a locked app; never keep plaintext credentials in the background UI.
- Clear decrypted caches, search indexes, clipboard ownership state where possible, and temporary files on lock.
- Failed attempts should be handled by OS-level authentication policies; no homegrown PIN brute-force counter as a substitute for OS protection.

### 3.4 Recovery

- Offer a separately created, high-entropy recovery key during setup, with clear instructions to store it offline.
- Recovery key wraps the vault encryption key independently and is never stored as plaintext alongside the database.
- Recovery must be explicitly initiated, logged locally, and followed by re-enrollment of device keys.
- Explain that losing all authorized keys and the recovery key makes the vault unrecoverable.

## 4. Information architecture

Left sidebar:

1. Dashboard
2. Banks
3. Debit Cards
4. Credit Cards
5. Other Vault Items (e.g., DigiLocker)
6. Recently Updated
7. Settings

Each bank opens a detail screen with sections below. Support multiple accounts, login profiles, apps, and cards per bank.

### 4.1 Bank record

**Identity:** Bank name, display nickname, optional logo, notes, tags.

**Basic details:** Customer ID (including previous IDs), account number, account holder, account type, branch name, IFSC, MICR (optional), registered mobile/email (optional), user ID/username, linked account notes.

**Web access:** Login URL, user ID, password, previous passwords (optional historical entries), transaction password, previous transaction passwords, last updated date, notes.

**Mobile app:** App name, login ID, login PIN, previous login PINs, transaction PIN, previous transaction PINs, app notes.

**Cards:** One-to-many debit and credit cards, with card nickname, network, cardholder name, card number, expiry month/year, CVC/CVV, PIN and optional old PIN history. Mask by default; reveal only with explicit action and preferably step-up authentication.

**Security questions:** One-to-many question/answer pairs, encrypted as secrets and hidden by default.

**Other:** Support custom fields with types: plain text, secret, date, URL, multiline note.

### 4.2 Non-bank record

Examples: DigiLocker. Fields: title, username/ID, password, PIN, recovery information, notes, custom fields, change history.

### 4.3 Credit card record

Credit cards can exist independently of bank records and later be linked to a bank. Store issuer, card nickname, cardholder, card number, expiry, CVC, PIN, previous PINs, billing cycle information (optional), and notes.

### 4.4 Historical secrets

- Secret history is **opt-in per field**, not automatically retained.
- Show previous values only on explicit reveal and after re-authentication.
- Each history entry includes type, encrypted value, optional date and note.
- Allow permanent deletion of historical values; warn that backups may still contain earlier copies.
- Do not show old passwords or PINs in previews, search results, or activity logs.

## 5. Data model

Suggested normalized entities:

- `Vault`: id, schemaVersion, creationDate, keyMetadata
- `Bank`: id, name, nickname, notes, timestamps
- `BankAccount`: id, bankId, holder, type, accountNumber, customerId, branch, ifsc, micr, contactFields
- `AccessProfile`: id, bankId, channel(web/mobile), displayName, url, username, secretRefs, notes
- `Card`: id, bankId(nullable), type, issuer, nickname, holder, panSecretRef, expirySecretRef, cvcSecretRef, pinSecretRef, notes
- `Secret`: id, kind, encryptedPayload, createdAt, updatedAt
- `SecretHistory`: id, secretId, encryptedOldValue, recordedAt, note
- `SecurityQuestion`: id, bankId, question, answerSecretRef
- `OtherItem`: id, type, title, fields, timestamps
- `CustomField`: id, ownerType, ownerId, label, valueType, encryptedValue

Identifiers and relationships should not leak secrets. Prefer encrypting sensitive metadata (including account identifiers, usernames, bank associations, and notes) rather than just passwords. Keep searchable indexes in memory only while unlocked.

## 6. Encryption and persistence

- Use a vetted authenticated-encryption implementation, e.g. CryptoKit AES-GCM, with unique nonces and authenticated associated data binding ciphertext to record and field identity.
- Generate a random 256-bit vault data encryption key using the system CSPRNG.
- Protect/wrap that key with a Keychain/Secure Enclave-backed access-control design. Secure Enclave keys do not directly encrypt arbitrary SQLite files; use them for an appropriate key-agreement or wrapping construction.
- Use encrypted field payloads or an audited encrypted database solution; ordinary SQLite/SQLCipher configuration must be reviewed for WAL, journal, temporary files, crash recovery, and metadata leakage.
- Never persist plaintext search indexes, decrypted thumbnails, logs, or autosave drafts.
- Use atomic migrations, backup-before-migration, integrity checks, and rollback on failure.
- Keep encryption formats versioned for future key rotation.
- Store only the minimum unencrypted bootstrap metadata needed to open the vault.

## 7. User experience

### 7.1 First run

1. Welcome: explain offline storage and unrecoverable-key risks.
2. Verify Touch ID availability and enroll key protection.
3. Generate vault key and initialize encrypted database.
4. Create and confirm recovery key storage.
5. Set auto-lock timeout and optional clipboard clearing.
6. Open empty dashboard.

### 7.2 Main interface

- Native macOS layout: sidebar, searchable list, detail panel.
- Clear bank headings and grouped sections: Basic Details, Web Access, Mobile App, Cards, Security Questions, Custom Fields.
- Mask all passwords, PINs, full card numbers, and security answers by default.
- Copy buttons next to secrets, with optional re-authentication for high-risk fields.
- Auto-clear copied secrets after a configurable interval (default 20 seconds) **only if clipboard still contains the app's copied value**; explain that clipboard history managers may retain copies.
- No secret content in notifications, Spotlight indexing, Quick Look, app switcher previews where preventable, or accessibility labels unless explicitly revealed.
- Use native macOS secure text inputs and minimize plaintext lifetime.
- Keyboard navigation, VoiceOver support, dark/light appearance, responsive window resizing.

### 7.3 Dashboard

Show counts of banks, accounts, debit cards, credit cards, and other items. Display recently edited item names only while unlocked. Never show secret values on dashboard.

### 7.4 Search

Search bank names, nicknames, tags, usernames and optional account last-four digits only while unlocked. Never index passwords, PINs, CVCs, or security answers.

## 8. Import and export

- Support importing the user's existing Markdown structure with a **preview and explicit field mapping**. Do not automatically treat all Markdown as safe or complete.
- Warn that Markdown source files may contain plaintext secrets; offer guidance for secure deletion and backup review after migration, without promising guaranteed secure erase on SSDs.
- Default export: password-protected, authenticated encrypted archive with a strong key derivation function (e.g. Argon2id where available and audited).
- Plaintext Markdown/CSV export must be an advanced, explicitly confirmed action, with a clear warning and optional immediate cleanup guidance.
- Never export secret history unless explicitly selected.
- Test round-trip import/export and schema migration.

## 9. Backup and restore

- Manual encrypted backup to a user-selected local folder or external drive.
- Optional scheduled encrypted backups, disabled by default.
- Restore requires the backup decryption credential and validates integrity before replacing current data.
- Support recovery from damaged files where feasible without weakening authentication.
- Document how Time Machine interacts with the encrypted vault, and prevent accidental plaintext backup artifacts.

## 10. Settings

- Auto-lock timeout
- Require authentication on each secret reveal (on/off; default on for card PIN, CVC and security answers)
- Clipboard clearing interval
- Enable/disable optional iPhone approval (future feature)
- Manage recovery key and key rotation
- Encrypted backup/restore
- Import/export
- Data integrity check
- App version, local privacy policy, security architecture summary

## 11. Security and privacy constraints

- No credentials in logs, crash reports, analytics, exceptions, debug traces, or test snapshots.
- No remote telemetry or network requests by default.
- Avoid embedding third-party web views or running remote scripts.
- Protect against malicious import content and SQL injection through parameterized queries and strict parsing.
- Use OS-provided authentication prompts, not custom imitation Touch ID screens.
- Limit sensitive information exposed through screenshots and window previews as much as macOS allows; acknowledge screenshots cannot be completely prevented.
- No security claim that the app is immune to malware, a compromised user session, or physical attacks on an unlocked device.
- Code signing, hardened runtime, dependency review, static analysis, and targeted penetration testing before storing live credentials.

## 12. Engineering deliverables

1. SwiftUI macOS project with reproducible build instructions.
2. Documented threat model and cryptographic key lifecycle.
3. Encrypted storage layer and migrations.
4. Touch ID-gated unlock and tested recovery workflow.
5. CRUD for banks, accounts, web/mobile profiles, cards, security questions and custom items.
6. Secret masking, reveal, secure copy and lock handling.
7. Markdown importer with mapping preview; encrypted backup/restore.
8. Unit, integration, and security tests.
9. Signed/notarized distributable app or documented local build process.
10. Optional separately scoped iPhone unlock feasibility report and companion prototype.

## 13. Acceptance criteria

- [ ] Vault cannot be opened after fresh launch without authorized authentication and usable cryptographic key access.
- [ ] Touch ID failure/cancellation does not expose records or plaintext caches.
- [ ] Lock on sleep, screen lock, session switch and inactivity works reliably.
- [ ] All sensitive data is encrypted on disk, including database journals, backups and secret history.
- [ ] Multiple accounts and cards per bank work correctly.
- [ ] All specified fields can be created, edited, masked, revealed, copied and deleted.
- [ ] Secret history is optional and deletable.
- [ ] Search works while unlocked and yields nothing while locked.
- [ ] Markdown import requires confirmation and handles malformed input safely.
- [ ] Encrypted backup can be restored on a clean installation using documented recovery material.
- [ ] Losing device authorization without recovery does not silently grant alternative access.
- [ ] No plaintext secrets appear in logs, Spotlight, crash reports or app notifications.
- [ ] Offline operation works for all v1 features.
- [ ] iPhone unlock, if implemented, requires actual cryptographic approval and never unlocks from proximity alone.

## 14. Recommended implementation phases

**Phase 1 — Secure foundation:** threat model, crypto/key management, Touch ID, recovery, encrypted persistence, locking.

**Phase 2 — Vault features:** bank/account/card models, UI, CRUD, secure reveal/copy, search, custom fields.

**Phase 3 — Portability and polish:** Markdown import, encrypted backup/restore, migration tests, accessibility, signing/notarization.

**Phase 4 — Optional iPhone unlock:** feasibility assessment, explicit protocol design, companion implementation, independent security review.

## 15. Decisions requiring owner approval

1. Is Touch ID mandatory, or should an independently protected recovery mechanism be available during normal use?
2. Should old passwords/PINs be retained at all, and if so for how long?
3. Should full card CVC values be stored? Prefer avoiding CVC storage unless genuinely necessary.
4. Should encrypted backups be manual only or scheduled?
5. Is a strictly offline app mandatory, even if that rules out standard cross-device passkey flows?

**Build priority:** Security and recoverability take precedence over UI convenience. Do not ship an unreviewed custom cryptographic proximity-unlock protocol.
