import AppKit
import CoreGraphics
import Foundation

/// Raw metadata extracted from `CGWindowListCopyWindowInfo` for a status-level window.
public struct RawStatusWindowInfo: Equatable, Sendable {
    public let windowID: CGWindowID
    public let ownerPID: pid_t
    public let ownerName: String
    public let windowName: String?
    public let layer: Int32
    public let bounds: CGRect
    public let alpha: Double
    public let isOnScreen: Bool
    public let bundleIdentifier: String?

    public init(
        windowID: CGWindowID,
        ownerPID: pid_t,
        ownerName: String,
        windowName: String? = nil,
        layer: Int32 = Int32(CGWindowLevelForKey(.statusWindow)),
        bounds: CGRect,
        alpha: Double = 1.0,
        isOnScreen: Bool = true,
        bundleIdentifier: String? = nil
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.windowName = windowName
        self.layer = layer
        self.bounds = bounds
        self.alpha = alpha
        self.isOnScreen = isOnScreen
        self.bundleIdentifier = bundleIdentifier
    }
}

/// Scans macOS status-level windows (`kCGStatusWindowLevel`) to discover menu bar icons
/// and isolate items hidden to the left of Barveil's separator.
public final class MenuBarWindowScanner: Sendable {
    public static let statusWindowLevel: Int32 = Int32(CGWindowLevelForKey(.statusWindow))

    private static let ignoredOwnerNames: Set<String> = [
        "Window Server",
        "Dock"
    ]

    public init() {}

    /// Reads all live `CGWindowListCopyWindowInfo` entries for the current desktop session.
    public func snapshotRawWindows() -> [RawStatusWindowInfo] {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        return rawList.compactMap { entry -> RawStatusWindowInfo? in
            guard let windowNumber = entry[kCGWindowNumber as String] as? UInt32,
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = entry[kCGWindowLayer as String] as? Int32,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                return nil
            }

            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            let windowName = entry[kCGWindowName as String] as? String
            let alpha = (entry[kCGWindowAlpha as String] as? Double) ?? 1.0
            let isOnScreen = (entry[kCGWindowIsOnscreen as String] as? Bool) ?? false
            let bundleID = NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier

            return RawStatusWindowInfo(
                windowID: CGWindowID(windowNumber),
                ownerPID: ownerPID,
                ownerName: ownerName,
                windowName: windowName,
                layer: layer,
                bounds: bounds,
                alpha: alpha,
                isOnScreen: isOnScreen,
                bundleIdentifier: bundleID
            )
        }
    }

    /// Scans live windows and returns items positioned to the left of the separator.
    public func scanHiddenItems(
        separatorMinX: CGFloat,
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        excludedWindowIDs: Set<CGWindowID> = []
    ) -> [MenuBarItem] {
        let windows = snapshotRawWindows()
        return Self.filterHiddenItems(
            from: windows,
            separatorMinX: separatorMinX,
            ownPID: ownPID,
            excludedWindowIDs: excludedWindowIDs
        )
    }

    /// Scans all valid status bar items and classifies them relative to an optional separator x-coordinate.
    public func scanAllItems(
        separatorMinX: CGFloat?,
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        excludedWindowIDs: Set<CGWindowID> = []
    ) -> [MenuBarItem] {
        let windows = snapshotRawWindows()
        return Self.filterStatusItems(
            from: windows,
            separatorMinX: separatorMinX,
            ownPID: ownPID,
            excludedWindowIDs: excludedWindowIDs,
            hiddenOnly: false
        )
    }

    /// Pure, unit-testable window filter that selects valid status bar icon windows to the left of `separatorMinX`.
    public static func filterHiddenItems(
        from windows: [RawStatusWindowInfo],
        separatorMinX: CGFloat,
        ownPID: pid_t,
        excludedWindowIDs: Set<CGWindowID> = [],
        maxMenuBarY: CGFloat = 64
    ) -> [MenuBarItem] {
        filterStatusItems(
            from: windows,
            separatorMinX: separatorMinX,
            ownPID: ownPID,
            excludedWindowIDs: excludedWindowIDs,
            hiddenOnly: true,
            maxMenuBarY: maxMenuBarY
        )
    }

    /// Filters raw window info records down to valid third-party/system status bar icons.
    public static func filterStatusItems(
        from windows: [RawStatusWindowInfo],
        separatorMinX: CGFloat?,
        ownPID: pid_t,
        excludedWindowIDs: Set<CGWindowID> = [],
        hiddenOnly: Bool,
        maxMenuBarY: CGFloat = 64
    ) -> [MenuBarItem] {
        let filtered = windows.filter { win in
            guard win.layer == statusWindowLevel else { return false }
            guard win.ownerPID != ownPID else { return false }
            guard !excludedWindowIDs.contains(win.windowID) else { return false }
            // On macOS 26+, Control Center owns remote status item windows whose kCGWindowName equals autosaveName.
            if let windowName = win.windowName, windowName.hasPrefix("com.barveil.") {
                return false
            }
            guard !ignoredOwnerNames.contains(win.ownerName) else { return false }
            guard win.alpha > 0.01 else { return false }
            guard win.bounds.width >= 4, win.bounds.width <= 400 else { return false }
            guard win.bounds.height >= 4, win.bounds.height <= maxMenuBarY else { return false }
            guard win.bounds.minY >= -4, win.bounds.minY <= maxMenuBarY else { return false }

            if hiddenOnly {
                guard let separatorMinX else { return false }
                return win.bounds.midX < separatorMinX
            }
            return true
        }

        return filtered
            .sorted { lhs, rhs in
                if lhs.bounds.minX != rhs.bounds.minX {
                    return lhs.bounds.minX < rhs.bounds.minX
                }
                return lhs.windowID < rhs.windowID
            }
            .map { win in
                let isLeftOfSeparator: Bool
                if let separatorMinX {
                    isLeftOfSeparator = win.bounds.midX < separatorMinX
                } else {
                    isLeftOfSeparator = false
                }
                let bundleID = win.bundleIdentifier ?? "pid.\(win.ownerPID).\(win.ownerName)"
                let displayName = win.ownerName.isEmpty ? bundleID : win.ownerName

                return MenuBarItem(
                    id: "\(bundleID):\(win.windowID)",
                    bundleIdentifier: bundleID,
                    appName: displayName,
                    section: isLeftOfSeparator ? .hidden : .visible,
                    windowID: win.windowID,
                    frame: win.bounds,
                    pid: win.ownerPID,
                    title: win.windowName
                )
            }
    }
}
