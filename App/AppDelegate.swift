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
    private let floatingBarController = FloatingBarController()
    private var fallbackStatusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var signalSources: [DispatchSourceSignal] = []

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let version = ProcessInfo.processInfo.operatingSystemVersion
        let routedEngine = EngineRouter.makeEngine(
            majorVersion: version.majorVersion,
            preferencesStore: preferencesStore
        )
        self.engine = routedEngine

        let permissions = PermissionManager.shared.snapshot()
        print("[Barveil] Launch initialized")
        print("[Barveil] macOS Version: \(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (\(ProcessInfo.processInfo.operatingSystemVersionString))")
        print("[Barveil] Active Engine: \(routedEngine.engineKind.description) (supportsFloatingBar=\(routedEngine.supportsFloatingBar))")
        print("[Barveil] Permissions -> Accessibility: \(permissions.accessibility.rawValue), FullDiskAccess: \(permissions.fullDiskAccess.rawValue), ScreenRecording: \(permissions.screenRecording.rawValue)")

        installSignalHandlers()

        proxyIconManager.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        proxyIconManager.onRestoreOriginalIcon = { [weak self] config in
            self?.preferencesStore.preferences.proxyIcons.removeAll { $0.id == config.id }
        }
        proxyIconManager.onRequestChangeIcon = { [weak self] _ in
            self?.openSettingsWindow()
        }
        proxyIconManager.start(with: preferencesStore.preferences.proxyIcons)

        if let legacyEngine = routedEngine as? LegacyMenuBarEngine {
            legacyEngine.onOpenSettings = { [weak self] in
                self?.openSettingsWindow()
            }
            legacyEngine.onFloatingBarToggle = { [weak self, weak legacyEngine] in
                guard let self, let legacyEngine, legacyEngine.expandMode == .floatingBar else {
                    return false
                }
                self.floatingBarController.toggle(for: legacyEngine) { [weak self] in
                    self?.openSettingsWindow()
                }
                return true
            }
            legacyEngine.start()
        } else {
            routedEngine.start()
            setupModernStatusItem()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        restoreAllOnExit()
    }

    public func restoreAllOnExit() {
        floatingBarController.dismiss()
        proxyIconManager.stop()
        engine?.restoreAllOnExit()
    }

    @objc
    public func openSettingsWindow() {
        if settingsWindow == nil {
            let kind = engine?.engineKind ?? EngineRouter.engineKind()
            let contentView = SettingsView(engineKind: kind)
            let hostingController = NSHostingController(rootView: contentView)
            let window = NSWindow(contentViewController: hostingController)
            window.title = "Barveil Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 560, height: 380))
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
            button.toolTip = "Barveil"
        }
        self.fallbackStatusItem = item
    }

    @objc
    private func handleModernStatusItemClick(_ sender: Any?) {
        openSettingsWindow()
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
