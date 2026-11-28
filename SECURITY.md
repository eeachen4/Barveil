# Security Policy

Because **Barveil** is distributed outside the Mac App Store (`com.apple.security.app-sandbox = false`) and interacts with macOS Accessibility, optional Screen Recording, and (on macOS 27+) Full Disk Access APIs, we take security and privacy seriously.

## Supported Versions

| Version | Supported |
| --- | --- |
| `1.x` (`main`) | Yes |

## Privacy & Security Guarantees

- **No telemetry or network calls**: Barveil operates 100% locally on your Mac and does not transmit screenshots, window lists, installed app lists, or configuration files over the network.
- **No persistent screen capture**: Optional Screen Recording access is used exclusively for one-shot `SCScreenshotManager.captureImage` snapshots when opening the macOS 14–26 Floating Bar; frames are released immediately on dismiss.
- **Atomic, reversible Control Center writes**: On macOS 27+, Control Center visibility modifications are preceded by an atomic backup to `~/Library/Application Support/Barveil/backup.json` and restored on exit.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report vulnerabilities privately via:
- **GitHub Security Advisories**: Use the **"Report a vulnerability"** button in the repository's **Security** tab (`https://github.com/eeachen4/Barveil/security/advisories/new`).

Please include:
1. A clear description of the vulnerability and potential impact.
2. Affected macOS version and Barveil commit/version.
3. Step-by-step reproduction instructions or a minimal proof of concept.

We aim to acknowledge reports within **72 hours** and coordinate a fix and disclosure timeline with you.
