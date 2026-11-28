import Foundation

/// Identifies the active underlying menu bar control strategy.
public enum EngineKind: String, Codable, Sendable, Equatable, CustomStringConvertible {
    case legacy
    case modern

    public var description: String {
        switch self {
        case .legacy:
            return "Legacy (macOS 14-26)"
        case .modern:
            return "Modern (macOS 27+)"
        }
    }
}

/// Domain errors emitted by `MenuBarEngine` implementations.
public enum MenuBarEngineError: Error, LocalizedError, Equatable, Sendable {
    case permissionRequired(PermissionKind)
    case itemNotFound(String)
    case backupFailed(String)
    case restoreFailed(String)
    case configurationWriteFailed(String)
    case unsupportedOperation(String)

    public var errorDescription: String? {
        switch self {
        case .permissionRequired(let kind):
            return "Missing required permission: \(kind.displayName)"
        case .itemNotFound(let id):
            return "Menu bar item not found: \(id)"
        case .backupFailed(let reason):
            return "Failed to back up menu bar configuration: \(reason)"
        case .restoreFailed(let reason):
            return "Failed to restore menu bar configuration: \(reason)"
        case .configurationWriteFailed(let reason):
            return "Failed to write menu bar configuration: \(reason)"
        case .unsupportedOperation(let reason):
            return "Unsupported operation: \(reason)"
        }
    }
}

/// Unified abstraction over macOS 14-26 (`LegacyMenuBarEngine`) and macOS 27+ (`ModernMenuBarEngine`).
@MainActor
public protocol MenuBarEngine: AnyObject {
    var engineKind: EngineKind { get }
    var isHidden: Bool { get }
    var supportsFloatingBar: Bool { get }

    func start()
    func fetchItems() async throws -> [MenuBarItem]
    func setHidden(_ hidden: Bool) throws
    func toggleHidden() throws
    func restoreAllOnExit()
}
