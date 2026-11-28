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

/// Result of a single read-only path open probe used by `PermissionManager.checkFullDiskAccess()`.
public enum PathAccessProbeResult: Equatable, Sendable {
    case readable
    case permissionDenied
    case notFound
}

/// Centralized, non-intrusive permission status checker and System Settings deep-link helper.
public final class PermissionManager: Sendable {
    public static let shared = PermissionManager()

    private let homeDirectoryProvider: @Sendable () -> String
    private let pathProbe: @Sendable (String) -> PathAccessProbeResult

    public init(
        homeDirectoryProvider: @escaping @Sendable () -> String = { NSHomeDirectory() },
        pathProbe: @escaping @Sendable (String) -> PathAccessProbeResult = { PermissionManager.defaultReadOnlyProbe(at: $0) }
    ) {
        self.homeDirectoryProvider = homeDirectoryProvider
        self.pathProbe = pathProbe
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

    /// Returns the ordered list of primary Full Disk Access probe paths for the given home directory.
    /// Prioritizes `/Library/Application Support/com.apple.TCC/TCC.db` and `~/Library/Preferences/com.apple.controlcenter.plist`
    /// so fresh macOS installations without Safari bookmarks never misclassify as `.unknown`.
    public static func fullDiskAccessProbePaths(homeDirectory: String) -> [String] {
        [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(homeDirectory)/Library/Application Support/com.apple.TCC/TCC.db",
            "\(homeDirectory)/Library/Preferences/com.apple.controlcenter.plist",
            "\(homeDirectory)/Library/Preferences/com.apple.TimeMachine.plist",
            "\(homeDirectory)/Library/Safari/Bookmarks.plist"
        ]
    }

    /// Probes Full Disk Access status non-destructively using read-only open checks on TCC-protected paths.
    public func checkFullDiskAccess() -> PermissionStatus {
        let home = homeDirectoryProvider()
        let systemTCCPath = "/Library/Application Support/com.apple.TCC/TCC.db"
        let userTCCPath = "\(home)/Library/Application Support/com.apple.TCC/TCC.db"
        let controlCenterPath = "\(home)/Library/Preferences/com.apple.controlcenter.plist"

        // Check system/user TCC databases first: if explicitly denied, Full Disk Access is definitely not granted
        // (avoids false positives on macOS 14-26 where com.apple.controlcenter.plist may be readable without FDA).
        var tccReadable = false
        for tccPath in [systemTCCPath, userTCCPath] {
            switch pathProbe(tccPath) {
            case .permissionDenied:
                return .denied
            case .readable:
                tccReadable = true
            case .notFound:
                continue
            }
        }

        // Verify Control Center plist accessibility as primary functional target.
        switch pathProbe(controlCenterPath) {
        case .permissionDenied:
            return .denied
        case .readable:
            return .granted
        case .notFound:
            if tccReadable {
                return .granted
            }
        }

        // Secondary fallbacks for environments where primary files are absent.
        let fallbackPaths = [
            "\(home)/Library/Preferences/com.apple.TimeMachine.plist",
            "\(home)/Library/Safari/Bookmarks.plist",
            "\(home)/Library/Containers/com.apple.Safari/Data/Library/Safari/Bookmarks.plist"
        ]
        var sawDenied = false
        for path in fallbackPaths {
            switch pathProbe(path) {
            case .readable:
                return .granted
            case .permissionDenied:
                sawDenied = true
            case .notFound:
                continue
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

    public static func defaultReadOnlyProbe(at path: String) -> PathAccessProbeResult {
        let fd = open(path, O_RDONLY)
        if fd >= 0 {
            close(fd)
            return .readable
        }
        let code = errno
        if code == EPERM || code == EACCES {
            return .permissionDenied
        }
        return .notFound
    }
}
