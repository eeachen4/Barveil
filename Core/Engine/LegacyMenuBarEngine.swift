import AppKit
import Foundation

/// Menu bar management engine for macOS 14 through macOS 26.
/// Full dual-status-item push hiding, auto-collapse, screen adaptation, and hotkeys are implemented in Milestone 2.
@MainActor
public final class LegacyMenuBarEngine: MenuBarEngine {
    public let engineKind: EngineKind = .legacy
    public private(set) var isHidden: Bool = false
    public var supportsFloatingBar: Bool { true }

    public init() {}

    public func start() {
        // Implemented in Milestone 2.
    }

    public func fetchItems() async throws -> [MenuBarItem] {
        return []
    }

    public func setHidden(_ hidden: Bool) throws {
        isHidden = hidden
    }

    public func toggleHidden() throws {
        try setHidden(!isHidden)
    }

    public func restoreAllOnExit() {
        isHidden = false
    }
}
