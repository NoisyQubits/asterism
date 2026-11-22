# Asterism (formerly Bank Vault): Threat Model & Key Lifecycle

Deliverable 2 from the specification. Keep this up to date as the design changes.

## Assets
All vault records: bank names, account numbers, customer IDs, logins, passwords, PINs, card data, security answers, secret history, notes, and the activity log.

## Protected against
| Threat | Mitigation |
|---|---|
| Someone copies the vault file, a backup, or a Time Machine snapshot | Everything is AES-256-GCM encrypted. Without the Secure Enclave key (bound to this Mac and Touch ID) or the recovery key, the file is useless. |
| Stolen or powered-off Mac | Vault starts locked. The device key is in the Secure Enclave, `WhenUnlockedThisDeviceOnly`, and needs Touch ID. |
| Someone at an unattended, logged-in Mac | Auto-lock (default 2 min). Immediate lock on sleep, display sleep, screen lock, screen saver and user switch. |
| Fingerprint added by someone with the Mac password | `biometryCurrentSet`: any change to enrolled fingerprints permanently invalidates the device key. The recovery key is then required. |
| Tampering with or swapping ciphertext between vaults or fields | GCM authentication. AAD and HKDF info are bound to the vault UUID and a purpose label. |
| Leaks via SQLite WAL/journal, temp files, search indexes | No database. One sealed blob is written atomically. Search runs only in memory while unlocked. The directory has `.metadata_never_index`. |
| Leaks via clipboard | Copies are marked Concealed/Transient and kept off Universal Clipboard. Cleared after 20 s (only if still ours) and on lock and quit. |
| Over-the-shoulder viewing | Everything sensitive is masked by default. Reveals auto-hide after 30 s. PINs, CVV and answers need Touch ID by default. |
| Network exfiltration by the app itself | App Sandbox. The only network use is **Get Icons**, which runs when you ask and sends nothing but website addresses (no cookies, no third-party services). No third-party dependencies. |

## Not protected against
- Malware or another process running as your user while the vault is unlocked (it could read memory or the screen, or log keystrokes).
- A compromised macOS, or an attacker with root or kernel access.
- Someone using your Mac while the vault is unlocked.
- Clipboard managers that ignore the nspasteboard.org markers.
- Screen capture tools that ignore `NSWindow.sharingType = .none`.
- "Require Touch ID to reveal" is an app-level check, not a cryptographic one: the data is already decrypted in memory while the vault is unlocked.

## Key lifecycle

```
                       ┌──────────── vault.bvault (JSON) ───────────┐
 DEK (256-bit random) ─┤ payload = AES-GCM(DEK, contents, AAD=vaultId)│
   │                   │ deviceSlot   = wrap(DEK) → SE key            │
   │                   │ recoverySlot = wrap(DEK) → recovery key      │
   │                   └──────────────────────────────────────────────┘
   ├─ Device slot: ephemeral P-256 ECDH with a Secure Enclave P-256 key
   │    (.privateKeyUsage + .biometryCurrentSet) → HKDF-SHA256 → AES-GCM
   └─ Recovery slot: 256-bit recovery key → HKDF-SHA256(salt) → AES-GCM
```

| Event | What happens |
|---|---|
| **Setup** | Generate DEK and SE key. Wrap the DEK to the SE key, then **verify with a real Touch ID unwrap**. Generate the recovery key and wrap the DEK to it. The user must type the recovery key back. Only then is the file written. |
| **Unlock** | Touch ID evaluation, then the SE performs ECDH (the hardware enforces biometry), then the DEK is unwrapped and the payload decrypted. If Touch ID fails or is cancelled, nothing is decrypted. |
| **Lock** | DEK and decrypted contents are dropped. The clipboard is cleared if it still holds our copy. The UI tree is torn down. |
| **Fingerprints changed** | The SE key becomes unusable and unlock reports this. The user unlocks with the recovery key, a new SE key is enrolled automatically, and the event is logged. |
| **Re-enroll Touch ID** | New SE key, DEK re-wrapped. The old key handle is discarded. |
| **Rotate keys** | New DEK, new SE key and new recovery key. The payload is re-encrypted and the previous file generation is deleted. Older backups still open with the old recovery key. |
| **Backup** | Copy of the encrypted file. Restoring on another Mac requires the recovery key that was current when the backup was made. |
| **Restore** | Decrypt and authenticate with the recovery key **before** replacing anything. The current vault is archived first, then Touch ID is re-enrolled. |

## Files
`~/Library/Containers/com.personal.bankvault/Data/Library/Application Support/BankVault/`
- `vault.bvault`: current vault (0600)
- `vault.previous.bvault`: previous generation, for crash recovery. Deleted after key rotation or a history purge.
- `vault-before-restore-*.bvault`: archived copy kept when a restore replaces the vault

UserDefaults stores only non-secret preferences: auto-lock time, clipboard interval, toggles and last backup date.
