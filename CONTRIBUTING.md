# Contributing to Barveil

Thank you for your interest in contributing to **Barveil**! This document outlines our development setup, architecture principles, and pull request workflow.

## Prerequisites

- **macOS 14.0+** (Sonoma or newer)
- **Xcode 15.0+** / Swift 5.10+
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`) — required if you add, remove, or rename source files so `Barveil.xcodeproj` stays synchronized with `Package.swift`.

## Getting Started

1. Fork the repository and clone your fork locally:
   ```bash
   git clone https://github.com/<your-username>/Barveil.git
   cd Barveil
   ```
2. Build and run the unit test suite:
   ```bash
   swift build
   swift test
   ```
3. Open `Barveil.xcodeproj` in Xcode to run and debug the menu bar app on your Mac.

## Engineering Principles

Please review [AGENTS.md](AGENTS.md) for detailed architectural invariants. In short:

- **Dual-Engine Compatibility**: Keep macOS 14–26 (`LegacyMenuBarEngine`) and macOS 27+ (`ModernMenuBarEngine`) cleanly separated behind `MenuBarEngine` and routed via `EngineRouter`.
- **Zero Screen Recording Hard Dependency**: Core hiding and proxy icon workflows must function without Screen Recording permission. Never introduce a background `SCStream`.
- **Safe Exit Restoration**: Any feature that hides or alters system menu bar state must cleanly revert inside `restoreAllOnExit()`.
- **Headless Testability**: Place testable state machines, coordinate math, and storage logic in `Core/` (`BarveilCore`) with injectable dependencies so `swift test` runs reliably in CI.

## Commit Message Convention

Barveil follows [Conventional Commits](https://www.conventionalcommits.org/):

- `feat(legacy): ...` — new feature in a module (`legacy`, `modern`, `floating-bar`, `proxy`, `ui`, `permissions`)
- `fix(scope): ...` — bug fix
- `docs: ...` — documentation updates
- `test: ...` — adding or improving tests
- `refactor(scope): ...` — code restructuring without behavior change
- `chore: ...` — build, CI, or repository maintenance

## Pull Request Checklist

Before opening a pull request:

- [ ] If files were added/removed/moved, ran `xcodegen generate` and verified `Barveil.xcodeproj` builds cleanly.
- [ ] `swift build` completes with **zero errors and zero warnings**.
- [ ] `swift test` passes all existing and newly added unit tests.
- [ ] Verified `Resources/Info.plist` (`LSUIElement = true`) and `Resources/Barveil.entitlements` (`com.apple.security.app-sandbox = false`) remain intact.
- [ ] Updated `README.md` or `CHANGELOG.md` if user-facing behavior changed.
