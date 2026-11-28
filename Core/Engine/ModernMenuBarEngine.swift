import Foundation

/// Menu bar management engine for macOS 27+ (`MenuBarAgent` single-window architecture).
/// Full Control Center config persistence, backup, and rollback are implemented in Milestone 3.
@MainActor
public final class ModernMenuBarEngine: MenuBarEngine {
    public let engineKind: EngineKind = .modern
    public private(set) var isHidden: Bool = false
    public var supportsFloatingBar: Bool { false }

    public init() {}

    public func start() {
        // Implemented in Milestone 3.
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
