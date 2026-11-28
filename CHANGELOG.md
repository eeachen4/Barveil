# Changelog

All notable changes to **Barveil** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Native macOS `AppIcon` (`Resources/Assets.xcassets/AppIcon.appiconset`) wired into `Barveil.xcodeproj`.
- Open-source repository governance (`LICENSE`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `CHANGELOG.md`, `.editorconfig`).
- AI coding agent guidance in `AGENTS.md`.
- GitHub Actions CI workflow (`.github/workflows/ci.yml`), issue forms, and pull request template.

## [1.0.0] - 2026-11-28

### Added
- **Project Foundation & Permissions**: Native Swift + AppKit + SwiftUI architecture (`com.barveil.app`, `LSUIElement = true`, non-sandboxed, min macOS 14.0), dual-engine `EngineRouter`, and `PermissionManager` with System Settings deep links.
- **Legacy Engine (macOS 14–26)**: Dual `NSStatusItem` push hiding (`10_000 pt` / `variableLength`), cursor-leave auto-collapse, multi-display non-notch auto-expand (`auxiliaryTopLeftArea`), global `⌃⌥H` Carbon hotkey, and exit/signal restoration hooks.
- **Modern Engine (macOS 27+)**: `MenuBarAgent`-compatible app enumeration via `NSWorkspace` + Control Center configuration, `ControlCenterConfigStore` with atomic `backup.json` backup/rollback and Dry-Run mode, defensive `.permissionRequired(.fullDiskAccess)` handling, and unified JSON `PreferencesStore`.
- **Floating Bar Preview (macOS 14–26)**: `kCGStatusWindowLevel` window scanner, one-shot concurrent `ScreenCaptureKit` (`SCScreenshotManager`) snapshots without persistent `SCStream`, graceful app-icon fallback when Screen Recording is ungranted, frosted non-activating `NSPanel` anchored `6 pt` below the Barveil button with edge overflow clamping, and AX-first / synthetic-`CGEvent` fallback click forwarding.
- **Proxy Icon Engine**: Custom SF Symbol and `18×18 pt` scaled/cropped PNG/SVG proxy `NSStatusItem`s with `isTemplate` light/dark adaptation, `NSWorkspace` auto-mount/auto-destroy lifecycle, left-click action forwarding, and right-click context menus.
- **Settings UI & Release Tooling**: Native `NavigationSplitView` settings window (General, Menu Bar Items, Custom Icons, Permissions), `SMAppService.mainApp` launch at login, Universal Binary (`arm64 + x86_64`) `scripts/build_release.sh`, and comprehensive `README.md`.
