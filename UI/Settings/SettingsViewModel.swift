import AppKit
import BarveilCore
import Combine
import Foundation

/// Sidebar navigation tabs for the native Barveil Settings window.
public enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case menuBarItems
    case customIcons
    case permissions

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: return "General"
        case .menuBarItems: return "Menu Bar Items"
        case .customIcons: return "Custom Icons"
        case .permissions: return "Permissions"
        }
    }

    public var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .menuBarItems: return "menubar.rectangle"
        case .customIcons: return "sparkles.rectangle.stack"
        case .permissions: return "lock.shield"
        }
    }
}

/// Discovered application option used in the Custom Icons target picker.
public struct AppPickerCandidate: Identifiable, Hashable {
    public var id: String { bundleIdentifier }
    public let bundleIdentifier: String
    public let appName: String
    public let icon: NSImage

    public init(bundleIdentifier: String, appName: String, icon: NSImage) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.icon = icon
    }
}

/// Main-actor view model coordinating Settings UI with active `MenuBarEngine`, `PreferencesStore`,
/// `ProxyIconManager`, `PermissionManager`, and `LaunchAtLoginManager`.
@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public var selectedTab: SettingsTab = .general
    @Published public var items: [MenuBarItem] = []
    @Published public var isLoadingItems: Bool = false
    @Published public var isHidden: Bool = false
    @Published public var permissionSnapshot: PermissionSnapshot
    @Published public var launchAtLoginEnabled: Bool
    @Published public var launchAtLoginStatus: String
    @Published public var errorMessage: String?
    @Published public var missingPermissionKind: PermissionKind?

    public let engine: any MenuBarEngine
    public let preferencesStore: PreferencesStore
    public let proxyIconManager: ProxyIconManager
    public let permissionManager: PermissionManager
    public let osVersionDescription: String

    private var cancellables: Set<AnyCancellable> = []

    public init(
        engine: any MenuBarEngine,
        preferencesStore: PreferencesStore,
        proxyIconManager: ProxyIconManager,
        permissionManager: PermissionManager = .shared,
        osVersionDescription: String = ProcessInfo.processInfo.operatingSystemVersionString
    ) {
        self.engine = engine
        self.preferencesStore = preferencesStore
        self.proxyIconManager = proxyIconManager
        self.permissionManager = permissionManager
        self.osVersionDescription = osVersionDescription
        self.isHidden = engine.isHidden
        self.permissionSnapshot = permissionManager.snapshot()
        self.launchAtLoginEnabled = LaunchAtLoginManager.isEnabled || preferencesStore.preferences.launchAtLogin
        self.launchAtLoginStatus = LaunchAtLoginManager.statusDescription

        preferencesStore.$preferences
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] prefs in
                self?.applyPreferences(prefs)
            }
            .store(in: &cancellables)
    }

    public var engineKind: EngineKind { engine.engineKind }
    public var supportsFloatingBar: Bool { engine.supportsFloatingBar }

    public var preferences: BarveilPreferences {
        get { preferencesStore.preferences }
        set { preferencesStore.preferences = newValue }
    }

    public func refreshAll() {
        refreshPermissions()
        refreshLaunchAtLoginStatus()
        Task {
            await refreshItems()
        }
    }

    public func refreshPermissions() {
        permissionSnapshot = permissionManager.snapshot()
    }

    public func refreshLaunchAtLoginStatus() {
        launchAtLoginStatus = LaunchAtLoginManager.statusDescription
        if LaunchAtLoginManager.isEnabled {
            launchAtLoginEnabled = true
        }
    }

    public func refreshItems() async {
        isLoadingItems = true
        defer { isLoadingItems = false }
        do {
            let fetched = try await engine.fetchItems()
            self.items = fetched.map { item in
                var copy = item
                if let savedSection = preferencesStore.preferences.itemSections[item.bundleIdentifier] {
                    copy.section = savedSection
                }
                return copy
            }
            self.isHidden = engine.isHidden
            self.errorMessage = nil
            self.missingPermissionKind = nil
        } catch let engineError as MenuBarEngineError {
            handleEngineError(engineError)
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    public func toggleHidden() {
        do {
            try engine.toggleHidden()
            isHidden = engine.isHidden
            errorMessage = nil
            missingPermissionKind = nil
        } catch let engineError as MenuBarEngineError {
            handleEngineError(engineError)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func updateSection(_ section: MenuBarSection, for item: MenuBarItem) {
        preferencesStore.setSection(section, for: item.bundleIdentifier)
        if let idx = items.firstIndex(where: { $0.id == item.id }) {
            items[idx].section = section
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            preferencesStore.preferences.launchAtLogin = enabled
            launchAtLoginEnabled = enabled
            launchAtLoginStatus = LaunchAtLoginManager.statusDescription
            errorMessage = nil
        } catch {
            preferencesStore.preferences.launchAtLogin = enabled
            launchAtLoginEnabled = LaunchAtLoginManager.isEnabled
            launchAtLoginStatus = LaunchAtLoginManager.statusDescription
            errorMessage = "Login item registration requires running from bundled Barveil.app (\(error.localizedDescription))."
        }
    }

    public func applyPreferences(_ prefs: BarveilPreferences) {
        if let legacy = engine as? LegacyMenuBarEngine {
            legacy.expandMode = prefs.expandMode
            legacy.autoCollapseEnabled = prefs.autoCollapseEnabled
            legacy.autoCollapseDelay = prefs.autoCollapseDelay
            legacy.autoExpandOnExternalDisplay = prefs.autoExpandOnExternalDisplay
            legacy.hotkeyDescriptor = prefs.hotkey
        } else if let modern = engine as? ModernMenuBarEngine {
            modern.applyHotkey(prefs.hotkey)
        }
        proxyIconManager.updateConfigs(prefs.proxyIcons)
    }

    public func upsertProxyIcon(_ config: ProxyIconConfig) {
        var list = preferencesStore.preferences.proxyIcons
        if let idx = list.firstIndex(where: { $0.id == config.id }) {
            list[idx] = config
        } else {
            list.append(config)
        }
        preferencesStore.preferences.proxyIcons = list
        proxyIconManager.updateConfigs(list)
    }

    public func removeProxyIcon(id: UUID) {
        var list = preferencesStore.preferences.proxyIcons
        list.removeAll { $0.id == id }
        preferencesStore.preferences.proxyIcons = list
        proxyIconManager.removeConfig(id: id)
    }

    public func openSystemSettings(for kind: PermissionKind) {
        permissionManager.openSystemSettings(for: kind)
    }

    public func requestPermission(for kind: PermissionKind) {
        switch kind {
        case .accessibility:
            _ = permissionManager.requestAccessibilityPrompt()
            permissionManager.openSystemSettings(for: .accessibility)
        case .screenRecording:
            _ = permissionManager.requestScreenRecording()
            permissionManager.openSystemSettings(for: .screenRecording)
        case .fullDiskAccess:
            permissionManager.openSystemSettings(for: .fullDiskAccess)
        }
        refreshPermissions()
    }

    public func icon(for item: MenuBarItem) -> NSImage {
        if let modern = engine as? ModernMenuBarEngine {
            return modern.icon(for: item)
        }
        return MenuBarCaptureService.fallbackIcon(for: item)
    }

    public func availableApplicationsForPicker() -> [AppPickerCandidate] {
        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.barveil.app"
        var byBundle: [String: AppPickerCandidate] = [:]

        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier,
                  !bundleID.isEmpty,
                  bundleID != ownBundleID,
                  app.activationPolicy == .accessory || app.activationPolicy == .regular else {
                continue
            }
            let icon: NSImage
            if let url = app.bundleURL {
                icon = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                icon = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil) ?? NSImage()
            }
            byBundle[bundleID] = AppPickerCandidate(
                bundleIdentifier: bundleID,
                appName: app.localizedName ?? bundleID,
                icon: icon
            )
        }

        return byBundle.values.sorted {
            $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
        }
    }

    private func handleEngineError(_ error: MenuBarEngineError) {
        errorMessage = error.localizedDescription
        if case .permissionRequired(let kind) = error {
            missingPermissionKind = kind
        }
    }
}
