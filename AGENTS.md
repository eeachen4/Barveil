# AGENTS.md — AI Coding Agent Guidelines for Barveil

This file provides repository-specific architecture rules, invariants, build/test commands, and conventions for AI coding agents working on **Barveil** (`com.barveil.app`).

---

## 1. Project Snapshot

- **App**: Barveil (`com.barveil.app`), a native macOS menu bar icon manager.
- **Stack**: Swift 5.10+ / Swift 6 toolchain compatible, AppKit + SwiftUI, minimum deployment target **macOS 14.0**.
- **Distribution Model**: Standalone outside the Mac App Store (`LSUIElement = true` in `Resources/Info.plist`, `com.apple.security.app-sandbox = false` in `Resources/Barveil.entitlements`).
- **Dual Project Setup**:
  - `Package.swift` (Swift Package Manager) — fast CLI builds and unit tests (`swift build`, `swift test`).
  - `project.yml` -> `Barveil.xcodeproj` (XcodeGen) — full macOS `.app` bundle with `Info.plist`, entitlements, and Universal Binary Release builds.

### Module Dependency Graph

```text
BarveilCore (Core/)  <──  BarveilUI (UI/)  <──  Barveil (App/)
       ▲                         ▲
       └──────── BarveilTests (Tests/BarveilTests/) ───┘
```

- Keep business logic, OS APIs, state machines, capture, and proxy management inside `Core/` (`BarveilCore`) so they remain unit-testable without launching a GUI app host.
- Keep SwiftUI views, AppKit panels, and view models inside `UI/` (`BarveilUI`).
- Keep app entry point, lifecycle hooks, and signal handling inside `App/` (`Barveil`).

---

## 2. Non-Negotiable Architectural Invariants

Agents MUST preserve these invariants in every change:

1. **Dual-Engine OS Version Routing (`EngineRouter`)**:
   - `ProcessInfo.processInfo.operatingSystemVersion.majorVersion <= 26` -> `LegacyMenuBarEngine`
   - `majorVersion >= 27` -> `ModernMenuBarEngine`
   - Keep `EngineRouter.engineKind(forMajorVersion:)` and `EngineRouter.makeEngine(majorVersion:preferencesStore:)` injectable for deterministic unit tests.
2. **Zero Screen Recording Strong Dependency**:
   - Core hiding, inline expand, and proxy icon features MUST work with zero Screen Recording permission.
   - Never invoke `SCShareableContent` or `CGRequestScreenCaptureAccess()` unless Screen Recording is already granted or the user explicitly clicks a permission prompt button.
   - **Never introduce a persistent `SCStream` background polling loop.** Floating bar previews must strictly use one-shot `SCScreenshotManager.captureImage` via `withTaskGroup` on panel open and clear cached frames immediately on dismiss (`MenuBarCaptureService.clearCache()`).
3. **Guaranteed Exit Restoration**:
   - Hidden icons MUST never be left stranded off-screen or disabled in Control Center if Barveil exits.
   - Preserve `restoreAllOnExit()` in `AppDelegate.applicationWillTerminate`, `SIGTERM`/`SIGINT` signal handlers, and `NSSupportsAutomaticTermination = false` / `NSSupportsSuddenTermination = false` in `Resources/Info.plist`.
4. **Safe Control Center Backup & Rollback (macOS 27+)**:
   - `ControlCenterConfigStore` must always back up original entries (`.present(Bool)` and `.absent`) to `~/Library/Application Support/Barveil/backup.json` before mutating any plist key, and never overwrite pre-Barveil originals on subsequent hides.
   - Missing Full Disk Access must return `MenuBarEngineError.permissionRequired(.fullDiskAccess)` defensively — never crash or force-unwrap.
5. **Concurrency & State-Sync Safety**:
   - Annotate AppKit/SwiftUI-facing classes with `@MainActor`.
   - Avoid default parameter expressions referencing `@MainActor`-isolated static properties/initializers (use `nonisolated static let` or optional defaults resolved inside the `@MainActor` body).
   - Never mutate `PreferencesStore.preferences` inside a Combine sink triggered by `PreferencesStore.$preferences` (prevents infinite recursion / stack overflow).
6. **XcodeGen Preservation Rule**:
   - Do **not** add `info:` or `entitlements:` generation blocks back into `project.yml` unless all keys are declared there; `project.yml` intentionally references `INFOPLIST_FILE: Resources/Info.plist` and `CODE_SIGN_ENTITLEMENTS: Resources/Barveil.entitlements` so `xcodegen generate` never overwrites them.

---

## 3. Build, Test, and Verification Commands

Run these checks after modifying code:

```bash
# 1. Regenerate Xcode project if files were added, removed, or renamed
xcodegen generate

# 2. Fast build & unit test suite (must pass with 0 errors and 0 warnings)
swift build
swift test

# 3. Verify macOS .app bundle builds via Xcode project
xcodebuild \
  -project Barveil.xcodeproj \
  -scheme Barveil \
  -configuration Debug \
  CODE_SIGNING_ALLOWED=NO \
  build

# 4. Validate release script syntax (and optionally run Universal Release build)
bash -n scripts/build_release.sh
```

> **Note for Sandboxed CI/Agent Environments**: If the host sandbox restricts default Clang/Swift module caches or nested macro sandboxing, pass temporary cache paths (`CLANG_MODULE_CACHE_PATH=/tmp/barveil-modcache SWIFT_MODULECACHE_PATH=/tmp/barveil-modcache`) and `--disable-sandbox` (for `swift build`/`swift test`) or `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'` (for `xcodebuild` only during verification; never commit `-disable-sandbox` into `project.yml`).

---

## 4. Coding & Testing Conventions

- **Design for Testability**: Extract pure logic (state machines like `LegacyHidingStateMachine`, coordinate math like `FloatingBarLayout`, window filtering like `MenuBarWindowScanner.filterHiddenItems`) and inject system dependencies (`ProxyStatusItemHandle`, file URLs, permission closures, Dry-Run flags) so tests run headlessly and deterministically without touching the user's live macOS preferences.
- **Zero Warnings**: Treat Swift compiler warnings (including Swift 6 actor-isolation and capture-list warnings) as bugs to fix before committing.
- **No Uncommitted Build Artifacts**: Never commit `.build/`, `DerivedData/`, `dist/`, `*.app`, `*.dmg`, or `xcuserdata/`.
- **Conventional Commits**: Use structured commit messages (`feat(scope): ...`, `fix(scope): ...`, `refactor(scope): ...`, `docs: ...`, `test: ...`, `chore: ...`).
- **Update Docs & Tests Together**: When adding a feature, preference, or permission behavior, add/update corresponding unit tests in `Tests/BarveilTests/` and update `README.md` / `CHANGELOG.md` when user-facing behavior changes.
