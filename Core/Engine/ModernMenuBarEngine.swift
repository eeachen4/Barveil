import AppKit
import Combine
import Foundation

/// Menu bar management engine for macOS 27+ (`MenuBarAgent` single-window architecture).
/// Enumerates menu bar apps without Screen Recording permission using `NSWorkspace` + Control Center config,
/// renders icons via `NSWorkspace.shared.icon(forFile:)`, and safely backs up/restores Control Center visibility flags.
@MainActor
public final class ModernMenuBarEngine: MenuBarEngine, ObservableObject {
    public let engineKind: EngineKind = .modern
    public var supportsFloatingBar: Bool { false }

    @Published public private(set) var isHidden: Bool = false
    @Published public private(set) var lastError: MenuBarEngineError?

    public let configStore: ControlCenterConfigStore
    public let preferencesStore: PreferencesStore
    private let hotkeyManager = GlobalHotkeyManager()
    private var isStarted: Bool = false

    public init(
        configStore: ControlCenterConfigStore = ControlCenterConfigStore(),
        preferencesStore: PreferencesStore? = nil
    ) {
        self.configStore = configStore
        self.preferencesStore = preferencesStore ?? PreferencesStore()
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        hotkeyManager.register(preferencesStore.preferences.hotkey) { [weak self] in
            try? self?.toggleHidden()
        }
    }

    /// Enumerates menu bar candidates without Screen Recording by merging `NSWorkspace.shared.runningApplications`
    /// with Control Center menu bar configuration entries.
    public func fetchItems() async throws -> [MenuBarItem] {
        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.barveil.app"
        var itemsByBundleID: [String: MenuBarItem] = [:]

        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier,
                  !bundleID.isEmpty,
                  bundleID != ownBundleID,
                  app.activationPolicy == .accessory || app.activationPolicy == .regular else {
                continue
            }

            let section = preferencesStore.section(for: bundleID)
            itemsByBundleID[bundleID] = MenuBarItem(
                id: bundleID,
                bundleIdentifier: bundleID,
                appName: app.localizedName ?? bundleID,
                section: section,
                windowID: nil,
                frame: .zero,
                pid: app.processIdentifier
            )
        }

        // Enrich with apps recorded in Control Center plist if Full Disk Access is granted.
        if let configured = try? configStore.readConfiguredVisibility() {
            for (bundleID, _) in configured where bundleID != ownBundleID && itemsByBundleID[bundleID] == nil {
                let appName = Self.resolveAppName(for: bundleID)
                let section = preferencesStore.section(for: bundleID)
                itemsByBundleID[bundleID] = MenuBarItem(
                    id: bundleID,
                    bundleIdentifier: bundleID,
                    appName: appName,
                    section: section,
                    windowID: nil,
                    frame: .zero,
                    pid: nil
                )
            }
        }

        return itemsByBundleID.values.sorted {
            $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
        }
    }

    /// Renders an application icon for a menu bar item using `NSWorkspace.shared.icon(forFile:)`.
    public func icon(for item: MenuBarItem) -> NSImage {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleIdentifier) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        if let pid = item.pid,
           let runningApp = NSRunningApplication(processIdentifier: pid),
           let bundleURL = runningApp.bundleURL {
            return NSWorkspace.shared.icon(forFile: bundleURL.path)
        }
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: item.appName) ?? NSImage()
    }

    public func setHidden(_ hidden: Bool) throws {
        do {
            let hiddenIDs = preferencesStore.preferences.itemSections
                .filter { $0.value == .hidden || $0.value == .alwaysHidden }
                .map(\.key)
            let alwaysHiddenIDs = Set(
                preferencesStore.preferences.itemSections
                    .filter { $0.value == .alwaysHidden }
                    .map(\.key)
            )

            if hidden {
                _ = try configStore.setVisibility(false, for: hiddenIDs)
            } else {
                _ = try configStore.restoreFromBackup(excluding: alwaysHiddenIDs)
            }

            isHidden = hidden
            lastError = nil
        } catch let engineError as MenuBarEngineError {
            lastError = engineError
            throw engineError
        }
    }

    public func toggleHidden() throws {
        try setHidden(!isHidden)
    }

    public func restoreAllOnExit() {
        hotkeyManager.unregister()
        isStarted = false
        do {
            _ = try configStore.restoreFromBackup()
            isHidden = false
            lastError = nil
        } catch let engineError as MenuBarEngineError {
            lastError = engineError
        } catch {
            lastError = .restoreFailed(error.localizedDescription)
        }
    }

    public func updateHotkey(_ descriptor: HotkeyDescriptor) {
        if preferencesStore.preferences.hotkey != descriptor {
            preferencesStore.preferences.hotkey = descriptor
        }
        applyHotkey(descriptor)
    }

    public func applyHotkey(_ descriptor: HotkeyDescriptor) {
        if isStarted && hotkeyManager.currentDescriptor != descriptor {
            hotkeyManager.register(descriptor) { [weak self] in
                try? self?.toggleHidden()
            }
        }
    }

    private static func resolveAppName(for bundleIdentifier: String) -> String {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return appURL.deletingPathExtension().lastPathComponent
        }
        return bundleIdentifier.split(separator: ".").last.map(String.init) ?? bundleIdentifier
    }
}
