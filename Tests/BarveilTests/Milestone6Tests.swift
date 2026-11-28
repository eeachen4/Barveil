import Carbon
import Foundation
import XCTest
@testable import BarveilCore
@testable import BarveilUI

final class Milestone6Tests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BarveilMilestone6Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try FileManager.default.removeItem(at: tempDir)
        }
    }

    @MainActor
    func testSettingsViewModelSynchronizesPreferencesWithLegacyEngine() {
        let prefsStore = PreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"))
        let engine = LegacyMenuBarEngine()
        let proxyManager = ProxyIconManager(
            statusItemFactory: { _, _, _ in DummyHandle() },
            runningAppsProvider: { [] }
        )

        let viewModel = SettingsViewModel(
            engine: engine,
            preferencesStore: prefsStore,
            proxyIconManager: proxyManager
        )

        XCTAssertEqual(viewModel.engineKind, .legacy)
        XCTAssertTrue(viewModel.supportsFloatingBar)

        viewModel.preferencesStore.preferences.expandMode = .floatingBar
        viewModel.preferencesStore.preferences.autoCollapseEnabled = false
        viewModel.preferencesStore.preferences.autoCollapseDelay = 9.0
        viewModel.preferencesStore.preferences.autoExpandOnExternalDisplay = false
        viewModel.preferencesStore.preferences.hotkey = HotkeyDescriptor(
            keyCode: UInt32(kVK_ANSI_B),
            modifiers: UInt32(controlKey | optionKey)
        )

        XCTAssertEqual(engine.expandMode, .floatingBar)
        XCTAssertFalse(engine.autoCollapseEnabled)
        XCTAssertEqual(engine.autoCollapseDelay, 9.0)
        XCTAssertFalse(engine.autoExpandOnExternalDisplay)
        XCTAssertEqual(engine.hotkeyDescriptor.displayString, "⌃⌥B")
    }

    @MainActor
    func testSettingsViewModelModernEngineDisablesFloatingBarAndPropagatesProxyIcons() {
        let prefsStore = PreferencesStore(fileURL: tempDir.appendingPathComponent("prefs.json"))
        let configStore = ControlCenterConfigStore(
            plistURL: tempDir.appendingPathComponent("cc.plist"),
            backupURL: tempDir.appendingPathComponent("backup.json"),
            isDryRun: true,
            fullDiskAccessProvider: { .granted },
            notifySystemChange: {}
        )
        let engine = ModernMenuBarEngine(configStore: configStore, preferencesStore: prefsStore)
        let proxyManager = ProxyIconManager(
            statusItemFactory: { _, _, _ in DummyHandle() },
            runningAppsProvider: { ["com.example.chat"] }
        )

        let viewModel = SettingsViewModel(
            engine: engine,
            preferencesStore: prefsStore,
            proxyIconManager: proxyManager
        )

        XCTAssertEqual(viewModel.engineKind, .modern)
        XCTAssertFalse(viewModel.supportsFloatingBar)

        let config = ProxyIconConfig(
            targetBundleID: "com.example.chat",
            targetAppName: "Chat",
            customIconType: .sfSymbol("message.fill"),
            isTemplate: true,
            clickAction: .forwardToOriginal
        )
        viewModel.upsertProxyIcon(config)
        XCTAssertEqual(prefsStore.preferences.proxyIcons.count, 1)
        XCTAssertEqual(proxyManager.mountedConfigIDs, [config.id])

        viewModel.removeProxyIcon(id: config.id)
        XCTAssertTrue(prefsStore.preferences.proxyIcons.isEmpty)
        XCTAssertTrue(proxyManager.mountedConfigIDs.isEmpty)
    }

    func testLaunchAtLoginStatusDescriptionIsNonEmpty() {
        XCTAssertFalse(LaunchAtLoginManager.statusDescription.isEmpty)
    }
}

@MainActor
private final class DummyHandle: ProxyStatusItemHandle {
    var image: NSImage?
    var toolTip: String?
    func presentContextMenu(_ menu: NSMenu) {}
    func remove() {}
}
