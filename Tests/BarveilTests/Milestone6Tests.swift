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
            backupURL: tempDir.appendingPathComponent("backup.json"),
            isDryRun: true,
            backend: InMemoryControlCenterPreferencesBackend(),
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

    @MainActor
    func testSetLaunchAtLoginFailureDoesNotDirtyPersistedPreferences() {
        struct MockLoginError: LocalizedError {
            var errorDescription: String? { "SMAppService failed" }
        }

        let prefsStore = PreferencesStore(fileURL: tempDir.appendingPathComponent("prefs-launch.json"))
        XCTAssertFalse(prefsStore.preferences.launchAtLogin)

        var systemLaunchAtLogin = false
        let engine = LegacyMenuBarEngine()
        let proxyManager = ProxyIconManager(
            statusItemFactory: { _, _, _ in DummyHandle() },
            runningAppsProvider: { [] }
        )

        let viewModel = SettingsViewModel(
            engine: engine,
            preferencesStore: prefsStore,
            proxyIconManager: proxyManager,
            launchAtLoginStateProvider: { systemLaunchAtLogin },
            launchAtLoginStatusProvider: { systemLaunchAtLogin ? "Enabled" : "Not Registered" },
            launchAtLoginSetter: { _ in throw MockLoginError() }
        )

        // Attempt to enable fails -> persisted preferences MUST stay false matching system state.
        viewModel.setLaunchAtLogin(true)
        XCTAssertFalse(prefsStore.preferences.launchAtLogin)
        XCTAssertFalse(viewModel.launchAtLoginEnabled)
        XCTAssertNotNil(viewModel.errorMessage)

        // Even if system was already enabled and disable fails -> persisted preferences stay true.
        systemLaunchAtLogin = true
        prefsStore.preferences.launchAtLogin = true
        viewModel.setLaunchAtLogin(false)
        XCTAssertTrue(prefsStore.preferences.launchAtLogin)
        XCTAssertTrue(viewModel.launchAtLoginEnabled)
    }

    @MainActor
    func testRefreshItemsCancelsStaleFetchAndKeepsLatestResults() async {
        let prefsStore = PreferencesStore(fileURL: tempDir.appendingPathComponent("prefs-refresh.json"))
        let slowEngine = SequencedMockEngine(responses: [
            (delayNanoseconds: 120_000_000, items: [
                MenuBarItem(id: "stale", bundleIdentifier: "com.example.stale", appName: "StaleApp", section: .visible)
            ]),
            (delayNanoseconds: 15_000_000, items: [
                MenuBarItem(id: "fresh", bundleIdentifier: "com.example.fresh", appName: "FreshApp", section: .visible)
            ])
        ])
        let proxyManager = ProxyIconManager(
            statusItemFactory: { _, _, _ in DummyHandle() },
            runningAppsProvider: { [] }
        )
        let viewModel = SettingsViewModel(
            engine: slowEngine,
            preferencesStore: prefsStore,
            proxyIconManager: proxyManager
        )

        // Start slow refresh #1, then immediately trigger faster refresh #2.
        viewModel.triggerRefreshItems()
        try? await Task.sleep(nanoseconds: 10_000_000)
        await viewModel.refreshItems()

        // Wait past slow refresh #1's original delay to verify it cannot overwrite fresh results.
        try? await Task.sleep(nanoseconds: 140_000_000)

        XCTAssertEqual(viewModel.items.map(\.bundleIdentifier), ["com.example.fresh"])
        XCTAssertFalse(viewModel.isLoadingItems)
    }
}

@MainActor
private final class SequencedMockEngine: MenuBarEngine {
    let engineKind: EngineKind = .legacy
    let supportsFloatingBar: Bool = true
    private(set) var isHidden: Bool = false

    private var responses: [(delayNanoseconds: UInt64, items: [MenuBarItem])]
    private var nextIndex: Int = 0

    init(responses: [(delayNanoseconds: UInt64, items: [MenuBarItem])]) {
        self.responses = responses
    }

    func start() {}

    func fetchItems() async throws -> [MenuBarItem] {
        let idx = min(nextIndex, max(0, responses.count - 1))
        nextIndex += 1
        let response = responses[idx]
        if response.delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: response.delayNanoseconds)
        }
        return response.items
    }

    func setHidden(_ hidden: Bool) throws { isHidden = hidden }
    func toggleHidden() throws { isHidden.toggle() }
    func restoreAllOnExit() { isHidden = false }
}

@MainActor
private final class DummyHandle: ProxyStatusItemHandle {
    var image: NSImage?
    var toolTip: String?
    func presentContextMenu(_ menu: NSMenu) {}
    func remove() {}
}
