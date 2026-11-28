# Barveil

[![CI](https://github.com/eeachen4/Barveil/actions/workflows/ci.yml/badge.svg)](https://github.com/eeachen4/Barveil/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/macOS-14.0%2B-blue.svg)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.10%2B-orange.svg)](https://swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

English | [简体中文](README_CN.md)

Native macOS menu bar icon manager (`com.barveil.app`) built with **Swift + AppKit + SwiftUI** (macOS 14.0+).

<p align="center">
  <img src="docs/images/social-preview.png" alt="Barveil — Native macOS Menu Bar Icon Manager" width="860" />
</p>

Barveil hides and organizes menu bar icons with a dual-engine architecture (macOS 14–26 & macOS 27+), provides an Ice Bar-style frosted floating bar preview for notched Macs, and lets you replace third-party menu bar icons with custom SF Symbols or PNG/SVG proxy icons — **without requiring Screen Recording permission for core functionality**.

---

## Screenshots

| Collapsed Menu Bar | Frosted Floating Bar (16 Hidden Icons Captured Live) |
| --- | --- |
| ![Collapsed Menu Bar](docs/images/menubar-collapsed.png) | ![Floating Bar Preview](docs/images/floating-bar.png) |

| Custom Proxy Icon (`18×18 pt` Monochrome) | Native Settings (`NavigationSplitView`) |
| --- | --- |
| ![Proxy Icon in Menu Bar](docs/images/menubar-proxy-icon.png) | ![Barveil Settings](docs/images/settings-general.png) |

<details>
<summary>More Settings Screenshots (Custom Icons & Permissions)</summary>

| Custom Proxy Icons | Real-time Permissions Center |
| --- | --- |
| ![Custom Icons](docs/images/settings-custom-icons.png) | ![Permissions](docs/images/settings-permissions.png) |

</details>

---

## Why Barveil?

| Capability | Barveil | Typical Menu Bar Managers |
| --- | --- | --- |
| **Core Hiding Without Screen Recording** | ✅ Zero Screen Recording required | Often requires Screen Recording up front |
| **Persistent Background `SCStream`** | ✅ Never used (one-shot `SCScreenshotManager` on open, cleared on close) | Some tools keep continuous capture streams |
| **Dual-Engine Architecture** | ✅ `Legacy` (macOS 14–26) + `Modern` (macOS 27+ `MenuBarAgent` ready) | Usually single-strategy |
| **Custom Third-Party Proxy Icons** | ✅ Built-in SF Symbol & `18×18 pt` PNG/SVG proxy engine | Rare or requires paid add-ons |
| **Safe Exit & Rollback Guarantee** | ✅ `applicationWillTerminate` + `SIGTERM`/`SIGINT` + `backup.json` | Varies |
| **Distribution & License** | ✅ Universal Binary (`arm64 + x86_64`), Homebrew Cask, MIT Open Source | Mixed / closed source |

---

## Install via Homebrew

```bash
brew install --cask eeachen4/tap/barveil
```

> **Note for self-signed pre-releases**: If macOS Gatekeeper blocks the first launch, run:
> ```bash
> xattr -cr /Applications/Barveil.app
> ```

To upgrade later:

```bash
brew upgrade --cask barveil
```

---

## Key Features

- **Dual-Engine Architecture (Automatic OS Routing)**
  - **Legacy Engine (`macOS 14–26`)**: Dual `NSStatusItem` push-hiding (`toggleItem` + `separatorItem` toggling between `10_000 pt` and `NSStatusItem.variableLength`), global `⌃⌥H` hotkey via Carbon `RegisterEventHotKey`, mouse-leave auto-collapse, and external non-notch display auto-expand (`NSScreen.main?.auxiliaryTopLeftArea != nil`).
  - **Modern Engine (`macOS 27+`)**: Built for `MenuBarAgent` single-window architecture. Enumerates apps via `NSWorkspace` + Control Center configuration without Screen Recording, backs up original visibility states to `~/Library/Application Support/Barveil/backup.json` before any change, supports exact rollback (including restoring originally absent keys), and handles missing Full Disk Access defensively without crashing.
- **Ice Bar-Style Floating Bar (`macOS 14–26`)**
  - Scans `kCGStatusWindowLevel` windows left of the divider via `CGWindowListCopyWindowInfo`.
  - Uses one-shot concurrent `ScreenCaptureKit` (`SCScreenshotManager.captureImage` via `withTaskGroup`) on panel open and immediately releases cached frames on dismiss — **never runs a persistent `SCStream`**.
  - Gracefully degrades to app icons + optional authorization badge if Screen Recording is not granted.
  - Non-activating frosted glass `NSPanel` anchored `6 pt` below the Barveil button with screen edge overflow clamping, click-outside & `Esc` dismiss, and Accessibility-first / synthetic-`CGEvent` fallback click forwarding.
- **Proxy Icon Engine (Custom Menu Bar Icons)**
  - Replace third-party status bar icons using SF Symbols or imported local PNG/SVG files normalized to `18×18 pt` with optional Monochrome Template (`isTemplate`) light/dark adaptation.
  - Automatically mounts when target apps launch and tears down when they quit (`NSWorkspace` observers).
  - Supports left-click forwarding (`AXUIElement` with `activate()` fallback), direct app activation, or Deep Link URL opening, plus right-click quick actions.
- **Exit & Crash-Signal Safety**
  - `applicationWillTerminate`, `SIGTERM`, and `SIGINT` handlers unconditionally call `restoreAllOnExit()` so hidden icons are never stranded.

---

## Architecture

```text
Barveil/
├── App/
│   ├── BarveilApp.swift                   # SwiftUI @main entry & Settings scene
│   └── AppDelegate.swift                  # Lifecycle, signal handlers, engine/proxy/floating bar wiring
├── Core/
│   ├── Engine/
│   │   ├── MenuBarItem.swift              # Unified item model & ExpandMode
│   │   ├── MenuBarEngine.swift            # Engine protocol & typed errors
│   │   ├── EngineRouter.swift             # Routes majorVersion <= 26 -> Legacy, >= 27 -> Modern
│   │   ├── LegacyHidingStateMachine.swift # Pure state machine for separator push & screen adaptation
│   │   ├── LegacyMenuBarEngine.swift      # macOS 14–26 dual-NSStatusItem engine
│   │   ├── ModernMenuBarEngine.swift      # macOS 27+ MenuBarAgent adapter
│   │   ├── ControlCenterConfigStore.swift # Safe plist read/write, Dry-Run, backup.json & rollback
│   │   ├── GlobalHotkeyManager.swift      # Carbon RegisterEventHotKey (default ⌃⌥H)
│   │   ├── PreferencesStore.swift         # Atomic JSON preferences persistence
│   │   └── LaunchAtLoginManager.swift     # SMAppService.mainApp wrapper
│   ├── Permissions/
│   │   └── PermissionManager.swift        # Accessibility, Full Disk Access & Screen Recording status + deep links
│   ├── Capture/
│   │   ├── MenuBarWindowScanner.swift     # kCGStatusWindowLevel window scanner & filter
│   │   ├── MenuBarCaptureService.swift    # One-shot SCScreenshotManager + fallback icons
│   │   ├── FloatingBarLayout.swift        # 6pt anchor & multi-screen edge overflow clamping
│   │   └── FloatingBarClickForwarder.swift# AXUIElement primary + CGEvent fallback click forwarder
│   └── Proxy/
│       ├── ProxyIconConfig.swift          # Proxy icon rule model
│       ├── ProxyIconManager.swift         # Dynamic NSStatusItem lifecycle & 18×18 pt icon renderer
│       └── EventForwarder.swift           # Left-click dispatch & right-click context menu
├── UI/
│   ├── FloatingBar/
│   │   ├── FloatingBarPanel.swift         # Borderless non-activating frosted NSPanel
│   │   ├── FloatingBarView.swift          # Ice Bar SwiftUI content view
│   │   └── FloatingBarController.swift    # Floating bar orchestration
│   └── Settings/
│       ├── SettingsViewModel.swift        # Main-actor state & engine synchronization
│       ├── SettingsView.swift             # Native NavigationSplitView shell
│       ├── GeneralSettingsView.swift      # Login item, expand mode, hotkey, auto-collapse, multi-display
│       ├── MenuBarItemsSettingsView.swift # App grouping + active engine indicator
│       ├── CustomIconsSettingsView.swift  # Proxy icon CRUD, SF Symbol picker & PNG/SVG importer
│       └── PermissionsSettingsView.swift  # Real-time permission cards & System Settings deep links
├── Resources/
│   ├── Info.plist                         # LSUIElement=true, com.barveil.app, min macOS 14.0
│   └── Barveil.entitlements               # Non-sandboxed standalone distribution
├── Tests/BarveilTests/                    # Unit test suites covering Milestones 1–6
├── scripts/build_release.sh               # Universal Binary (arm64 + x86_64) build, sign & notarize script
├── Package.swift                          # Swift Package Manager manifest
└── project.yml                            # XcodeGen specification generating Barveil.xcodeproj
```

---

## Requirements

- **macOS 14.0+** (Sonoma or newer)
- **Xcode 15.0+** / Swift 5.10+
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) if you modify `project.yml`

---

## Local Build & Testing

### 1. Swift Package Manager (Fast CLI Build & Unit Tests)

```bash
swift build
swift test
```

### 2. Xcode Project (`Barveil.xcodeproj`)

Open directly in Xcode:

```bash
open Barveil.xcodeproj
```

Or build from the command line via `xcodebuild`:

```bash
# Regenerate Barveil.xcodeproj after editing project.yml (optional)
xcodegen generate

# Build Debug Barveil.app bundle
xcodebuild \
  -project Barveil.xcodeproj \
  -scheme Barveil \
  -configuration Debug \
  CODE_SIGNING_ALLOWED=NO \
  build
```

### 3. Release Universal Binary (`arm64 + x86_64`) & Notarization

```bash
# Local unsigned Universal Binary build -> dist/Barveil.app
./scripts/build_release.sh

# Signed & notarized standalone distribution + DMG
SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="BarveilNotary" \
CREATE_DMG=1 \
./scripts/build_release.sh
```

---

## Permissions & On-Device Debugging

Barveil is distributed outside the Mac App Store (`com.apple.security.app-sandbox = false`, `LSUIElement = true`).

| Permission | Required? | Purpose | System Settings Deep Link |
| --- | --- | --- | --- |
| **Accessibility** | Recommended | Click forwarding from Floating Bar and Proxy Icons (`AXUIElement` / `CGEvent`) | `Privacy & Security → Accessibility` |
| **Full Disk Access** | macOS 27+ only | Safe reading, backup (`backup.json`), and rollback of Control Center menu bar visibility flags | `Privacy & Security → Full Disk Access` |
| **Screen Recording** | **Optional Enhancement** | Live high-DPI thumbnails inside the macOS 14–26 Floating Bar. Core hiding, inline expand, and proxy icons work with zero Screen Recording access. | `Privacy & Security → Screen & System Audio Recording` |

### Debugging Tips

1. **Menu Bar Layout (macOS 14–26)**: Launch Barveil from Xcode (`⌘R`). Look for the chevron toggle button (`chevron.right` / `chevron.left`) and the faint divider to its left. Hold `⌘` and drag third-party status icons to the left of the divider, then click the chevron or press `⌃⌥H`.
2. **Permission Resets After Re-signing**: If you rebuild with a different ad-hoc signature during development, macOS TCC may invalidate prior grants. Reset with:
   ```bash
   tccutil reset Accessibility com.barveil.app
   tccutil reset ScreenCapture com.barveil.app
   ```
3. **Emergency Restore**: Quitting Barveil (`⌘Q`, `SIGTERM`, or `SIGINT`) automatically restores the separator width (Legacy) or reverts `~/Library/Application Support/Barveil/backup.json` (Modern).
4. **SMAppService Login Item**: `Launch Barveil at Login` requires running from a bundled `Barveil.app` (built via Xcode or `scripts/build_release.sh`), not the bare `.build/debug/Barveil` binary.

---

## Roadmap

- [x] **v0.1.0 (Pre-release)**: Dual-engine routing (`Legacy` & `Modern`), separator push-hiding, Floating Bar one-shot Retina preview, Proxy Icon engine, native SwiftUI Settings, native AppIcon, Universal Binary DMG, Homebrew Cask (`eeachen4/tap/barveil`).
- [ ] **v0.2.0**: Custom shortcut recorder, Legacy dual-separator (`Always Hidden` section), in-app English/Chinese localization (`Localizable.xcstrings`), preferences import/export.
- [ ] **v1.0.0**: Sparkle in-app auto-updates, Apple Developer ID code signing & notarization, macOS 27 live `MenuBarAgent` validation.

---

## Contributing, AI Agents & Community

- **Contributing Guide**: See [CONTRIBUTING.md](CONTRIBUTING.md) for local workflow, Conventional Commits, and PR checklist.
- **AI Coding Agents**: See [AGENTS.md](AGENTS.md) for architecture invariants, module boundaries, and verification commands.
- **Changelog**: See [CHANGELOG.md](CHANGELOG.md) for release history.
- **Security**: See [SECURITY.md](SECURITY.md) for privacy guarantees and vulnerability reporting.
- **Code of Conduct**: Participation is governed by [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## License

Barveil is released under the [MIT License](LICENSE).

