import Carbon
import Foundation
import XCTest
@testable import BarveilCore

final class Milestone3Tests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BarveilMilestone3Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try FileManager.default.removeItem(at: tempDir)
        }
    }

    func testControlCenterStoreThrowsPermissionRequiredWithoutFullDiskAccess() throws {
        let plistURL = tempDir.appendingPathComponent("com.apple.controlcenter.plist")
        let backupURL = tempDir.appendingPathComponent("backup.json")

        let store = ControlCenterConfigStore(
            plistURL: plistURL,
            backupURL: backupURL,
            isDryRun: false,
            fullDiskAccessProvider: { .denied },
            notifySystemChange: {}
        )

        XCTAssertThrowsError(try store.readConfiguredVisibility()) { error in
            XCTAssertEqual(error as? MenuBarEngineError, .permissionRequired(.fullDiskAccess))
        }

        XCTAssertThrowsError(try store.setVisibility(false, for: ["com.example.chat"])) { error in
            XCTAssertEqual(error as? MenuBarEngineError, .permissionRequired(.fullDiskAccess))
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: plistURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testControlCenterStoreDryRunDoesNotModifyDisk() throws {
        let plistURL = tempDir.appendingPathComponent("com.apple.controlcenter.plist")
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let initial: [String: Any] = [
            ControlCenterConfigStore.plistKey(for: "com.example.alpha"): true
        ]
        let initialData = try PropertyListSerialization.data(fromPropertyList: initial, format: .binary, options: 0)
        try initialData.write(to: plistURL)

        let store = ControlCenterConfigStore(
            plistURL: plistURL,
            backupURL: backupURL,
            isDryRun: true,
            fullDiskAccessProvider: { .granted },
            notifySystemChange: {}
        )

        let hideResult = try store.setVisibility(false, for: ["com.example.alpha", "com.example.beta"])
        XCTAssertTrue(hideResult.isDryRun)
        XCTAssertFalse(hideResult.didWriteToDisk)
        XCTAssertEqual(hideResult.affectedKeys.count, 2)
        XCTAssertEqual(
            hideResult.backupSnapshot?.originalEntries[ControlCenterConfigStore.plistKey(for: "com.example.alpha")],
            .present(true)
        )
        XCTAssertEqual(
            hideResult.backupSnapshot?.originalEntries[ControlCenterConfigStore.plistKey(for: "com.example.beta")],
            .absent
        )

        // Disk plist must remain untouched, and backup.json should not be created in dry-run.
        let diskDataAfter = try Data(contentsOf: plistURL)
        XCTAssertEqual(diskDataAfter, initialData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))

        let restoreResult = try store.restoreFromBackup()
        XCTAssertTrue(restoreResult.isDryRun)
        XCTAssertFalse(restoreResult.didWriteToDisk)
        XCTAssertEqual(restoreResult.affectedKeys.count, 2)
        XCTAssertNil(restoreResult.backupSnapshot)
    }

    func testControlCenterStoreBackupAndExactRollback() throws {
        let plistURL = tempDir.appendingPathComponent("com.apple.controlcenter.plist")
        let backupURL = tempDir.appendingPathComponent("backup.json")

        let alphaKey = ControlCenterConfigStore.plistKey(for: "com.example.alpha")
        let betaKey = ControlCenterConfigStore.plistKey(for: "com.example.beta")
        let unrelatedKey = "UnrelatedSetting"

        let initial: [String: Any] = [
            alphaKey: true,
            unrelatedKey: "keep-me"
        ]
        let initialData = try PropertyListSerialization.data(fromPropertyList: initial, format: .binary, options: 0)
        try initialData.write(to: plistURL)

        var notifications = 0
        let store = ControlCenterConfigStore(
            plistURL: plistURL,
            backupURL: backupURL,
            isDryRun: false,
            fullDiskAccessProvider: { .granted },
            notifySystemChange: { notifications += 1 }
        )

        // First hide: alpha existed (true), beta was absent.
        let hideResult = try store.setVisibility(false, for: ["com.example.alpha", "com.example.beta"])
        XCTAssertTrue(hideResult.didWriteToDisk)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertEqual(notifications, 1)

        let afterHide = try store.readConfiguredVisibility()
        XCTAssertEqual(afterHide["com.example.alpha"], false)
        XCTAssertEqual(afterHide["com.example.beta"], false)

        // Second hide call must NOT overwrite original true/absent state in backup.json.
        _ = try store.setVisibility(false, for: ["com.example.alpha"])
        let loadedBackup = try XCTUnwrap(try store.loadBackup())
        XCTAssertEqual(loadedBackup.originalEntries[alphaKey], .present(true))
        XCTAssertEqual(loadedBackup.originalEntries[betaKey], .absent)

        // Restore must revert alpha -> true, delete beta completely, preserve unrelated key, and remove backup.json.
        let restoreResult = try store.restoreFromBackup()
        XCTAssertTrue(restoreResult.didWriteToDisk)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))

        let rawRestoredData = try Data(contentsOf: plistURL)
        let rawRestored = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: rawRestoredData, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(rawRestored[alphaKey] as? Bool, true)
        XCTAssertNil(rawRestored[betaKey])
        XCTAssertEqual(rawRestored[unrelatedKey] as? String, "keep-me")
    }

    @MainActor
    func testPreferencesStorePersistenceRoundTrip() {
        let prefsURL = tempDir.appendingPathComponent("preferences.json")
        let store = PreferencesStore(fileURL: prefsURL)
        store.preferences.launchAtLogin = true
        store.preferences.expandMode = .floatingBar
        store.preferences.autoCollapseEnabled = false
        store.preferences.autoCollapseDelay = 8.5
        store.preferences.autoExpandOnExternalDisplay = false
        store.preferences.hotkey = HotkeyDescriptor(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey | shiftKey))
        store.setSection(.hidden, for: "com.example.slack")
        store.setSection(.alwaysHidden, for: "com.example.updater")

        let reloaded = PreferencesStore(fileURL: prefsURL)
        XCTAssertEqual(reloaded.preferences, store.preferences)
        XCTAssertEqual(reloaded.section(for: "com.example.slack"), .hidden)
        XCTAssertEqual(reloaded.section(for: "com.example.updater"), .alwaysHidden)
        XCTAssertEqual(reloaded.section(for: "com.example.other"), .visible)
    }

    @MainActor
    func testModernEngineHidesAndRestoresOnExit() throws {
        let plistURL = tempDir.appendingPathComponent("com.apple.controlcenter.plist")
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let prefsURL = tempDir.appendingPathComponent("preferences.json")

        let prefsStore = PreferencesStore(fileURL: prefsURL)
        prefsStore.setSection(.hidden, for: "com.example.hiddenApp")
        prefsStore.setSection(.alwaysHidden, for: "com.example.alwaysHiddenApp")

        let configStore = ControlCenterConfigStore(
            plistURL: plistURL,
            backupURL: backupURL,
            isDryRun: false,
            fullDiskAccessProvider: { .granted },
            notifySystemChange: {}
        )
        let engine = ModernMenuBarEngine(configStore: configStore, preferencesStore: prefsStore)
        XCTAssertFalse(engine.supportsFloatingBar)
        XCTAssertEqual(engine.engineKind, .modern)

        try engine.setHidden(true)
        XCTAssertTrue(engine.isHidden)
        let hiddenState = try configStore.readConfiguredVisibility()
        XCTAssertEqual(hiddenState["com.example.hiddenApp"], false)
        XCTAssertEqual(hiddenState["com.example.alwaysHiddenApp"], false)

        // Expanding restores .hidden while keeping .alwaysHidden hidden.
        try engine.setHidden(false)
        XCTAssertFalse(engine.isHidden)
        let expandedState = try configStore.readConfiguredVisibility()
        XCTAssertNil(expandedState["com.example.hiddenApp"])
        XCTAssertEqual(expandedState["com.example.alwaysHiddenApp"], false)

        // Exit restores ALL items including .alwaysHidden.
        engine.restoreAllOnExit()
        let finalState = try configStore.readConfiguredVisibility()
        XCTAssertNil(finalState["com.example.hiddenApp"])
        XCTAssertNil(finalState["com.example.alwaysHiddenApp"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
    }

    @MainActor
    func testModernEngineDefensivePermissionErrorDoesNotCrash() {
        let plistURL = tempDir.appendingPathComponent("com.apple.controlcenter.plist")
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let prefsURL = tempDir.appendingPathComponent("preferences.json")

        let prefsStore = PreferencesStore(fileURL: prefsURL)
        prefsStore.setSection(.hidden, for: "com.example.app")

        let configStore = ControlCenterConfigStore(
            plistURL: plistURL,
            backupURL: backupURL,
            isDryRun: false,
            fullDiskAccessProvider: { .denied },
            notifySystemChange: {}
        )
        let engine = ModernMenuBarEngine(configStore: configStore, preferencesStore: prefsStore)

        XCTAssertThrowsError(try engine.setHidden(true)) { error in
            XCTAssertEqual(error as? MenuBarEngineError, .permissionRequired(.fullDiskAccess))
        }
        XCTAssertEqual(engine.lastError, .permissionRequired(.fullDiskAccess))
        XCTAssertFalse(engine.isHidden)
    }
}
