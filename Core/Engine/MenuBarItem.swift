import CoreGraphics
import Foundation

/// Logical visibility section of a menu bar status item.
public enum MenuBarSection: String, Codable, CaseIterable, Sendable, Equatable {
    case visible
    case hidden
    case alwaysHidden

    public var displayName: String {
        switch self {
        case .visible:
            return "Visible"
        case .hidden:
            return "Hidden"
        case .alwaysHidden:
            return "Always Hidden"
        }
    }
}

/// How hidden items are revealed when expanded (applicable to macOS 14-26 Legacy engine).
public enum ExpandMode: String, Codable, CaseIterable, Sendable, Equatable {
    case inline
    case floatingBar

    public var displayName: String {
        switch self {
        case .inline:
            return "Inline Expand"
        case .floatingBar:
            return "Floating Bar"
        }
    }
}

/// Unified representation of a third-party or system menu bar icon across engines.
public struct MenuBarItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let bundleIdentifier: String
    public let appName: String
    public var section: MenuBarSection
    public let windowID: CGWindowID?
    public let frame: CGRect
    public let pid: pid_t?
    public let title: String?

    public init(
        id: String,
        bundleIdentifier: String,
        appName: String,
        section: MenuBarSection = .visible,
        windowID: CGWindowID? = nil,
        frame: CGRect = .zero,
        pid: pid_t? = nil,
        title: String? = nil
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.section = section
        self.windowID = windowID
        self.frame = frame
        self.pid = pid
        self.title = title
    }
}

extension CGRect: @retroactive Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(origin.x)
        hasher.combine(origin.y)
        hasher.combine(size.width)
        hasher.combine(size.height)
    }
}
