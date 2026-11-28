import Carbon
import Foundation
import os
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
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let backend = InMemoryControlCenterPreferencesBackend()

        let store = ControlCenterConfigStore(
            backupURL: backupURL,
            isDryRun: false,
            backend: backend,
            fullDiskAccessProvider: { .denied },
            notifySystemChange: {}
        )

        XCTAssertThrowsError(try store.readConfiguredVisibility()) { error in
            XCTAssertEqual(error as? MenuBarEngineError, .permissionRequired(.fullDiskAccess))
        }

        XCTAssertThrowsError(try store.setVisibility(false, for: ["com.example.chat"])) { error in
            XCTAssertEqual(error as? MenuBarEngineError, .permissionRequired(.fullDiskAccess))
        }

        XCTAssertTrue(backend.snapshotEntries().isEmpty)
        XCTAssertEqual(backend.synchronizeCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testControlCenterStoreDryRunDoesNotModifyBackendOrDisk() throws {
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let alphaKey = ControlCenterConfigStore.plistKey(for: "com.example.alpha")
        let betaKey = ControlCenterConfigStore.plistKey(for: "com.example.beta")
        let backend = InMemoryControlCenterPreferencesBackend(
            initialEntries: [alphaKey: true]
        )

        let store = ControlCenterConfigStore(
            backupURL: backupURL,
            isDryRun: true,
            backend: backend,
            fullDiskAccessProvider: { .granted },
            notifySystemChange: {}
        )

        let hideResult = try store.setVisibility(false, for: ["com.example.alpha", "com.example.beta"])
        XCTAssertTrue(hideResult.isDryRun)
        XCTAssertFalse(hideResult.didWriteToDisk)
        XCTAssertEqual(hideResult.affectedKeys.count, 2)
        XCTAssertEqual(hideResult.backupSnapshot?.originalEntries[alphaKey], .present(true))
        XCTAssertEqual(hideResult.backupSnapshot?.originalEntries[betaKey], .absent)

        // Second dry-run hide preserves original entries and never touches backend or backup.json.
        let secondHide = try store.setVisibility(false, for: ["com.example.alpha", "com.example.gamma"])
        XCTAssertEqual(secondHide.backupSnapshot?.originalEntries[alphaKey], .present(true))
        XCTAssertEqual(secondHide.backupSnapshot?.originalEntries[betaKey], .absent)
        XCTAssertEqual(
            secondHide.backupSnapshot?.originalEntries[ControlCenterConfigStore.plistKey(for: "com.example.gamma")],
            .absent
        )
        XCTAssertEqual(backend.snapshotEntries(), [alphaKey: true])
        XCTAssertEqual(backend.synchronizeCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))

        // Partial dry-run rollback keeps excluded item in backup snapshot.
        let partialRestore = try store.restoreFromBackup(excluding: ["com.example.beta"])
        XCTAssertTrue(partialRestore.isDryRun)
        XCTAssertEqual(partialRestore.affectedKeys.count, 2)
        XCTAssertEqual(partialRestore.backupSnapshot?.originalEntries.keys.sorted(), [betaKey])

        // Full dry-run rollback empties backup snapshot cleanly.
        let finalRestore = try store.restoreFromBackup()
        XCTAssertTrue(finalRestore.isDryRun)
        XCTAssertFalse(finalRestore.didWriteToDisk)
        XCTAssertEqual(finalRestore.affectedKeys, [betaKey])
        XCTAssertNil(finalRestore.backupSnapshot)
    }

    func testControlCenterStoreBackupAndExactRollbackViaCFPreferencesBackend() throws {
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let alphaKey = ControlCenterConfigStore.plistKey(for: "com.example.alpha")
        let betaKey = ControlCenterConfigStore.plistKey(for: "com.example.beta")
        let unrelatedKey = "UnrelatedSetting"

        let backend = InMemoryControlCenterPreferencesBackend(
            initialEntries: [alphaKey: true],
            otherEntries: [unrelatedKey: "keep-me"]
        )

        let notificationCounter = OSAllocatedUnfairLock(initialState: 0)
        let store = ControlCenterConfigStore(
            backupURL: backupURL,
            isDryRun: false,
            backend: backend,
            fullDiskAccessProvider: { .granted },
            notifySystemChange: { notificationCounter.withLock { $0 += 1 } }
        )

        // First hide: alpha existed (true), beta was absent.
        let hideResult = try store.setVisibility(false, for: ["com.example.alpha", "com.example.beta"])
        XCTAssertTrue(hideResult.didWriteToDisk)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertEqual(backend.synchronizeCount, 1)
        XCTAssertEqual(notificationCounter.withLock { $0 }, 1)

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

        XCTAssertEqual(backend.snapshotEntries()[alphaKey], true)
        XCTAssertNil(backend.snapshotEntries()[betaKey])
        XCTAssertEqual(backend.snapshotOtherEntries()[unrelatedKey], "keep-me")
    }

    func testControlCenterStoreConcurrentReadsWritesAndBackupConsistency() async throws {
        let backupURL = tempDir.appendingPathComponent("concurrent-backup.json")
        let initialKeys = (0..<12).map { "com.example.app\($0)" }
        var seeded: [String: Bool] = [:]
        for (idx, bundleID) in initialKeys.enumerated() where idx % 2 == 0 {
            seeded[ControlCenterConfigStore.plistKey(for: bundleID)] = true
        }

        let backend = InMemoryControlCenterPreferencesBackend(initialEntries: seeded)
        let store = ControlCenterConfigStore(
            backupURL: backupURL,
            isDryRun: false,
            backend: backend,
            fullDiskAccessProvider: { .granted },
            notifySystemChange: {}
        )

        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<24 {
                let targetBundle = initialKeys[i % initialKeys.count]
                group.addTask {
                    if i % 3 == 0 {
                        _ = try store.readConfiguredVisibility()
                    } else {
                        _ = try store.setVisibility(false, for: [targetBundle])
                    }
                }
            }
            try await group.waitForAll()
        }

        // Verify original pre-Barveil states were never corrupted under concurrent writes.
        let backup = try XCTUnwrap(try store.loadBackup())
        for (idx, bundleID) in initialKeys.enumerated() {
            let key = ControlCenterConfigStore.plistKey(for: bundleID)
            if let entry = backup.originalEntries[key] {
                XCTAssertEqual(entry, idx % 2 == 0 ? .present(true) : .absent)
            }
        }

        // Full rollback restores exact initial backend dictionary and cleans up backup.json.
        _ = try store.restoreFromBackup()
        XCTAssertEqual(backend.snapshotEntries(), seeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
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
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let prefsURL = tempDir.appendingPathComponent("preferences.json")
        let backend = InMemoryControlCenterPreferencesBackend()

        let prefsStore = PreferencesStore(fileURL: prefsURL)
        prefsStore.setSection(.hidden, for: "com.example.hiddenApp")
        prefsStore.setSection(.alwaysHidden, for: "com.example.alwaysHiddenApp")

        let configStore = ControlCenterConfigStore(
            backupURL: backupURL,
            isDryRun: false,
            backend: backend,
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
        let backupURL = tempDir.appendingPathComponent("backup.json")
        let prefsURL = tempDir.appendingPathComponent("preferences.json")
        let backend = InMemoryControlCenterPreferencesBackend()

        let prefsStore = PreferencesStore(fileURL: prefsURL)
        prefsStore.setSection(.hidden, for: "com.example.app")

        let configStore = ControlCenterConfigStore(
            backupURL: backupURL,
            isDryRun: false,
            backend: backend,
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
