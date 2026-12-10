# Talachabi Bug Bounty & Vulnerability Disclosure Program

Talachabi is a free, open-source (GNU AGPL-3.0) zero-knowledge password manager. Security researchers are our strongest allies in protecting users' vaults.

---

## 1. Safe Harbor

We pledge not to pursue legal action against researchers who:
- Conduct security testing in good faith against their own test vaults, local builds, and test Google/Apple accounts.
- Avoid accessing, modifying, or exfiltrating any other user's data.
- Report findings privately and allow reasonable time for remediation before public disclosure.

---

## 2. How to Report a Vulnerability

**Do NOT open a public GitHub issue for security vulnerabilities.**

Instead, report privately using **GitHub Private Vulnerability Reporting**:
- Open the repository's **Security → Advisories → Report a vulnerability** page on GitHub (`https://github.com/mdalamins20/talachabi/security/advisories/new`).

Please include:
1. Affected component and version (e.g. Android app `1.0.0`, Chrome extension, `packages/core_crypto`).
2. Clear reproduction steps or proof-of-concept test case.
3. Security impact assessment (which invariant in `docs/THREAT_MODEL.md` is violated).

---

## 3. Response Timeline (SLA)

- **Acknowledgment:** Within **48 hours**.
- **Triage & Severity Classification:** Within **7 days**.
- **Fix & Coordinated Disclosure:** Standard **90-day** responsible disclosure window (accelerated to 7–14 days for Critical issues).

---

## 4. Severity Tiers & Qualifying Findings

Because Talachabi is a 100% free, zero-revenue open-source project, we publish transparent public credit (Security Hall of Fame + CVE attribution) and community-sponsored bounties as sponsorships grow.

| Severity | Examples |
| --- | --- |
| **Critical** | Cryptographic flaw breaking Argon2id or XChaCha20-Poly1305 confidentiality/integrity; Vault Key (VK) or Master Password leaked to disk, Drive, `chrome.storage.local`, or logs; AEAD AAD bypass enabling silent item substitution or downgrade. |
| **High** | Cross-origin iframe credential leak in Chrome extension; Android/iOS Autofill filling on mismatched or lookalike phishing domains; biometric gate bypass without master password fallback; plaintext secret surviving lock in storage or clipboard beyond configured policy. |
| **Medium** | HIBP k-anonymity violation (sending > 5 hash chars or running without opt-in); failure to clear sensitive clipboard when matching; bypass of `FLAG_SECURE` / `WDA_EXCLUDEFROMCAPTURE` / `sharingType`; local DoS corrupting vault file during atomic write. |
| **Low** | Minor UI spoofing, non-sensitive metadata leakage, or hardening improvements that do not directly expose vault secrets. |

---

## 5. Out of Scope

- Attacks requiring already-compromised physical/root/kernel access while the vault is unlocked (see `docs/THREAT_MODEL.md` Section 4).
- Brute-forcing a weak user-chosen master password offline when Argon2id parameters are honored.
- Findings in third-party services outside Talachabi's control (Google Drive infrastructure, Apple ID infrastructure, HIBP servers).
- Automated scanner noise without a demonstrable security impact.

---

## 6. Security Hall of Fame

Researchers who responsibly disclose verified vulnerabilities will be credited here (with their permission) upon patch release.

*(No vulnerabilities disclosed yet — be the first to help harden Talachabi!)*
