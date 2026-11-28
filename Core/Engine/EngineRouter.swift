import Foundation

/// Routes to the appropriate `MenuBarEngine` implementation based on macOS major version.
/// - macOS <= 26 -> `LegacyMenuBarEngine`
/// - macOS >= 27 -> `ModernMenuBarEngine`
public enum EngineRouter {
    /// Highest macOS major version handled by `LegacyMenuBarEngine`.
    public static let legacyMaxMajorVersion: Int = 26

    /// Determines the engine kind for a given macOS major version.
    public static func engineKind(
        forMajorVersion majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> EngineKind {
        if majorVersion <= legacyMaxMajorVersion {
            return .legacy
        } else {
            return .modern
        }
    }

    /// Instantiates the concrete engine matching the provided (or current) macOS major version.
    @MainActor
    public static func makeEngine(
        majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        preferencesStore: PreferencesStore? = nil
    ) -> any MenuBarEngine {
        let store = preferencesStore ?? PreferencesStore()
        switch engineKind(forMajorVersion: majorVersion) {
        case .legacy:
            let prefs = store.preferences
            let stateMachine = LegacyHidingStateMachine(
                isHidden: false,
                autoCollapseEnabled: prefs.autoCollapseEnabled,
                autoCollapseDelay: prefs.autoCollapseDelay,
                autoExpandOnExternalDisplay: prefs.autoExpandOnExternalDisplay
            )
            let engine = LegacyMenuBarEngine(stateMachine: stateMachine, preferencesStore: store)
            engine.expandMode = prefs.expandMode
            engine.hotkeyDescriptor = prefs.hotkey
            return engine
        case .modern:
            return ModernMenuBarEngine(preferencesStore: store)
        }
    }
}
