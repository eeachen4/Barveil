import AppKit
import BarveilCore
import BarveilUI
import Foundation
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public let preferencesStore = PreferencesStore()
    public let proxyIconManager = ProxyIconManager()
    public private(set) var engine: (any MenuBarEngine)?
    public private(set) var settingsViewModel: SettingsViewModel?

    private let floatingBarController = FloatingBarController()
    private var modernStatusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var signalSources: [DispatchSourceSignal] = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        setbuf(stdout, nil)
        NSApp.setActivationPolicy(.accessory)

        let version = ProcessInfo.processInfo.operatingSystemVersion
        let routedEngine = EngineRouter.makeEngine(
            majorVersion: version.majorVersion,
            preferencesStore: preferencesStore
        )
        self.engine = routedEngine

        let viewModel = SettingsViewModel(
            engine: routedEngine,
            preferencesStore: preferencesStore,
            proxyIconManager: proxyIconManager
        )
        self.settingsViewModel = viewModel

        let permissions = PermissionManager.shared.snapshot()
        print("[Barveil] Launch initialized")
        print("[Barveil] macOS Version: \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(ProcessInfo.processInfo.operatingSystemVersionString))")
        print("[Barveil] Active Engine: \(routedEngine.engineKind.description) (supportsFloatingBar=\(routedEngine.supportsFloatingBar))")
        print("[Barveil] Permissions -> Accessibility: \(permissions.accessibility.rawValue), FullDiskAccess: \(permissions.fullDiskAccess.rawValue), ScreenRecording: \(permissions.screenRecording.rawValue)")

        installSignalHandlers()

        proxyIconManager.onOpenSettings = { [weak self] in
            self?.openSettingsWindow(selecting: .general)
        }
        proxyIconManager.onRestoreOriginalIcon = { [weak self] config in
            self?.preferencesStore.preferences.proxyIcons.removeAll { $0.id == config.id }
        }
        proxyIconManager.onRequestChangeIcon = { [weak self] _ in
            self?.openSettingsWindow(selecting: .customIcons)
        }
        proxyIconManager.start(with: preferencesStore.preferences.proxyIcons)

        if let legacyEngine = routedEngine as? LegacyMenuBarEngine {
            legacyEngine.onOpenSettings = { [weak self] in
                self?.openSettingsWindow(selecting: .general)
            }
            legacyEngine.onFloatingBarToggle = { [weak self, weak legacyEngine] in
                guard let self, let legacyEngine, legacyEngine.expandMode == .floatingBar else {
                    return false
                }
                self.floatingBarController.toggle(for: legacyEngine) { [weak self] in
                    self?.openSettingsWindow(selecting: .general)
                }
                return true
            }
            proxyIconManager.eventForwarder.configureSyntheticClickFallback(
                temporarilyExpand: { [weak legacyEngine] in
                    guard let legacyEngine, legacyEngine.isHidden else { return false }
                    try? legacyEngine.setHidden(false)
                    // Allow WindowServer a brief frame to restore status item coordinates.
                    RunLoop.current.run(until: Date().addingTimeInterval(0.06))
                    return true
                },
                locateTargetFrame: { [weak legacyEngine] config in
                    let scanner = MenuBarWindowScanner()
                    var excluded: Set<CGWindowID> = []
                    if let sepID = legacyEngine?.separatorWindowID {
                        excluded.insert(sepID)
                    }
                    let items = scanner.scanAllItems(separatorMinX: nil, excludedWindowIDs: excluded)
                    let matching = items.filter { $0.bundleIdentifier == config.targetBundleID }
                    guard !matching.isEmpty else { return nil }
                    let candidates = matching.enumerated().map { idx, item in
                        ExtrasMenuBarItemCandidate(
                            index: idx,
                            title: item.title,
                            description: item.appName,
                            help: nil
                        )
                    }
                    if let matchedIdx = EventForwarder.selectMatchingChildIndex(
                        in: candidates,
                        targetTitle: config.targetItemTitle,
                        targetIndex: config.targetItemIndex
                    ), matching.indices.contains(matchedIdx) {
                        return matching[matchedIdx].frame
                    }
                    return matching.first?.frame
                },
                collapseAfterMenuClosed: { [weak legacyEngine] in
                    guard let legacyEngine, !legacyEngine.isHidden else { return }
                    try? legacyEngine.setHidden(true)
                }
            )
            legacyEngine.start()
        } else {
            routedEngine.start()
            setupModernStatusItem()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        restoreAllOnExit()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsWindow(selecting: .general)
        return true
    }

    public func restoreAllOnExit() {
        floatingBarController.dismiss()
        proxyIconManager.stop()
        engine?.restoreAllOnExit()
    }

    public func ensureSettingsViewModel() -> SettingsViewModel {
        if let existing = settingsViewModel {
            return existing
        }
        let activeEngine = engine ?? EngineRouter.makeEngine(preferencesStore: preferencesStore)
        self.engine = activeEngine
        let created = SettingsViewModel(
            engine: activeEngine,
            preferencesStore: preferencesStore,
            proxyIconManager: proxyIconManager
        )
        self.settingsViewModel = created
        return created
    }

    public func openSettingsWindow(selecting tab: SettingsTab = .general) {
        let viewModel = ensureSettingsViewModel()
        viewModel.selectedTab = tab

        if settingsWindow == nil {
            let hostingController = NSHostingController(rootView: SettingsView(viewModel: viewModel))
            let window = NSWindow(contentViewController: hostingController)
            window.title = "Barveil Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 780, height: 540))
            window.minSize = NSSize(width: 680, height: 460)
            window.center()
            window.isReleasedWhenClosed = false
            self.settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func setupModernStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "com.barveil.app.modern"
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: "Barveil")
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(handleModernStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Barveil (Left-click: Toggle, Right-click: Menu)"
        }
        self.modernStatusItem = item
    }

    @objc
    private func handleModernStatusItemClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)

        if isRightClick {
            presentModernContextMenu()
        } else {
            ensureSettingsViewModel().toggleHidden()
        }
    }

    private func presentModernContextMenu() {
        let menu = NSMenu()
        let toggleTitle = (engine?.isHidden ?? false) ? "Expand Menu Bar Items" : "Collapse Menu Bar Items"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuModernToggle), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit Barveil", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        guard let modernStatusItem else { return }
        modernStatusItem.menu = menu
        modernStatusItem.button?.performClick(nil)
        modernStatusItem.menu = nil
    }

    @objc
    private func menuModernToggle() {
        ensureSettingsViewModel().toggleHidden()
    }

    @objc
    private func menuOpenSettings() {
        openSettingsWindow(selecting: .general)
    }

    @objc
    private func menuQuit() {
        restoreAllOnExit()
        NSApp.terminate(nil)
    }

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.restoreAllOnExit()
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
