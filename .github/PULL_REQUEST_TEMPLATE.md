## Summary

<!-- Describe what this PR changes and why. Link related issues with `Closes #123`. -->

## Verification

- [ ] `swift build` passes with zero errors and zero warnings
- [ ] `swift test` passes all unit tests (including new tests for this change)
- [ ] If files were added/removed/renamed, regenerated `Barveil.xcodeproj` via `xcodegen generate` and verified `xcodebuild` succeeds
- [ ] Core hiding and proxy icon workflows still work without Screen Recording permission (no persistent `SCStream`)
- [ ] Exit restoration (`restoreAllOnExit()`) and backup/rollback invariants remain intact
- [ ] Updated `README.md` / `CHANGELOG.md` / `AGENTS.md` if applicable
