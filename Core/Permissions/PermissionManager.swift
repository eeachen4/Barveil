import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// macOS privacy permissions relevant to Barveil.
public enum PermissionKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case accessibility
    case fullDiskAccess
    case screenRecording

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .accessibility:
            return "Accessibility"
        case .fullDiskAccess:
            return "Full Disk Access"
        case .screenRecording:
            return "Screen Recording"
        }
    }

    public var localizedDescription: String {
        switch self {
        case .accessibility:
            return "Required for click forwarding, proxy icon triggers, and menu bar interactions."
        case .fullDiskAccess:
            return "Required on macOS 27+ to read and safely restore Control Center menu bar settings."
        case .screenRecording:
            return "Optional enhancement for live crisp thumbnails in the macOS 14-26 floating bar. Core hiding and proxy icons work without it."
        }
    }

    public var isOptionalEnhancement: Bool {
        self == .screenRecording
    }

    /// System Settings privacy pane deep-link URL.
    public var systemSettingsURL: URL {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .fullDiskAccess:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        }
    }
}

/// Authorization state of a macOS privacy permission.
public enum PermissionStatus: String, Codable, Equatable, Sendable {
    case granted
    case denied
    case unknown

    public var isGranted: Bool {
        self == .granted
    }
}

/// Point-in-time snapshot of all Barveil permissions.
public struct PermissionSnapshot: Equatable, Sendable {
    public let accessibility: PermissionStatus
    public let fullDiskAccess: PermissionStatus
    public let screenRecording: PermissionStatus

    public init(
        accessibility: PermissionStatus,
        fullDiskAccess: PermissionStatus,
        screenRecording: PermissionStatus
    ) {
        self.accessibility = accessibility
        self.fullDiskAccess = fullDiskAccess
        self.screenRecording = screenRecording
    }

    public func status(for kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .accessibility:
            return accessibility
        case .fullDiskAccess:
            return fullDiskAccess
        case .screenRecording:
            return screenRecording
        }
    }
}

/// Centralized, non-intrusive permission status checker and System Settings deep-link helper.
public final class PermissionManager: @unchecked Sendable {
    public static let shared = PermissionManager()

    private let homeDirectoryProvider: () -> String

    public init(homeDirectoryProvider: @escaping () -> String = { NSHomeDirectory() }) {
        self.homeDirectoryProvider = homeDirectoryProvider
    }

    /// Checks Accessibility trust without triggering a system prompt.
    public func checkAccessibility() -> PermissionStatus {
        AXIsProcessTrusted() ? .granted : .denied
    }

    /// Triggers the macOS Accessibility prompt if not yet granted.
    @discardableResult
    public func requestAccessibilityPrompt() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Checks Screen Recording permission without prompting or creating a capture stream.
    public func checkScreenRecording() -> PermissionStatus {
        CGPreflightScreenCaptureAccess() ? .granted : .denied
    }

    /// Requests Screen Recording permission on demand (only when user enables live thumbnails).
    @discardableResult
    public func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Probes Full Disk Access status non-destructively using read-only open checks on TCC-protected paths.
    public func checkFullDiskAccess() -> PermissionStatus {
        let home = homeDirectoryProvider()
        let probePaths = [
            "\(home)/Library/Application Support/com.apple.TCC/TCC.db",
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(home)/Library/Safari/Bookmarks.plist",
            "\(home)/Library/Containers/com.apple.Safari/Data/Library/Safari/Bookmarks.plist",
            "\(home)/Library/Preferences/com.apple.TimeMachine.plist"
        ]

        var sawDenied = false
        for path in probePaths {
            let fd = open(path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            let code = errno
            if code == EPERM || code == EACCES {
                sawDenied = true
            }
        }
        return sawDenied ? .denied : .unknown
    }

    /// Checks the status for a specific permission kind.
    public func status(for kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .accessibility:
            return checkAccessibility()
        case .fullDiskAccess:
            return checkFullDiskAccess()
        case .screenRecording:
            return checkScreenRecording()
        }
    }

    /// Returns a snapshot of all tracked permissions.
    public func snapshot() -> PermissionSnapshot {
        PermissionSnapshot(
            accessibility: checkAccessibility(),
            fullDiskAccess: checkFullDiskAccess(),
            screenRecording: checkScreenRecording()
        )
    }

    /// Opens the matching System Settings Privacy & Security pane.
    @MainActor
    @discardableResult
    public func openSystemSettings(for kind: PermissionKind) -> Bool {
        NSWorkspace.shared.open(kind.systemSettingsURL)
    }
}
