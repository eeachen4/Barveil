import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Snapshot entry rendered inside the Floating Bar.
public struct CapturedMenuBarItem: Identifiable {
    public var id: String { item.id }
    public let item: MenuBarItem
    public let snapshot: NSImage?
    public let fallbackIcon: NSImage
    public let usedFallback: Bool

    public var displayImage: NSImage {
        snapshot ?? fallbackIcon
    }

    public init(
        item: MenuBarItem,
        snapshot: NSImage?,
        fallbackIcon: NSImage,
        usedFallback: Bool
    ) {
        self.item = item
        self.snapshot = snapshot
        self.fallbackIcon = fallbackIcon
        self.usedFallback = usedFallback
    }
}

/// Output of a one-shot Floating Bar capture pass.
public struct FloatingBarCaptureBatch {
    public let items: [CapturedMenuBarItem]
    public let needsScreenRecordingPermission: Bool

    public init(items: [CapturedMenuBarItem], needsScreenRecordingPermission: Bool) {
        self.items = items
        self.needsScreenRecordingPermission = needsScreenRecordingPermission
    }
}

/// Performs one-shot, concurrent high-DPI menu bar icon captures via ScreenCaptureKit (`SCScreenshotManager`)
/// without ever starting a persistent `SCStream`. Immediately releases cached images when the floating bar closes,
/// and degrades cleanly to application icons when Screen Recording permission is not granted.
@MainActor
public final class MenuBarCaptureService: ObservableObject {
    @Published public private(set) var cachedItems: [CapturedMenuBarItem] = []
    @Published public private(set) var needsScreenRecordingPermission: Bool = false

    private let permissionManager: PermissionManager

    public init(permissionManager: PermissionManager = .shared) {
        self.permissionManager = permissionManager
    }

    /// Captures one single frame per hidden menu bar window concurrently via `withTaskGroup`.
    /// Never invokes `SCShareableContent` or triggers a system prompt when Screen Recording is ungranted.
    public func captureOnce(
        items: [MenuBarItem],
        backingScaleFactor: CGFloat = NSScreen.main?.backingScaleFactor ?? 2.0
    ) async -> FloatingBarCaptureBatch {
        let hasPermission = permissionManager.checkScreenRecording().isGranted
        guard hasPermission else {
            let fallbacks = items.map { item in
                CapturedMenuBarItem(
                    item: item,
                    snapshot: nil,
                    fallbackIcon: Self.fallbackIcon(for: item),
                    usedFallback: true
                )
            }
            cachedItems = fallbacks
            needsScreenRecordingPermission = true
            return FloatingBarCaptureBatch(items: fallbacks, needsScreenRecordingPermission: true)
        }

        let scWindowsByID: [CGWindowID: SCWindow]
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            var map: [CGWindowID: SCWindow] = [:]
            for window in content.windows {
                map[window.windowID] = window
            }
            scWindowsByID = map
        } catch {
            let fallbacks = items.map { item in
                CapturedMenuBarItem(
                    item: item,
                    snapshot: nil,
                    fallbackIcon: Self.fallbackIcon(for: item),
                    usedFallback: true
                )
            }
            cachedItems = fallbacks
            needsScreenRecordingPermission = false
            return FloatingBarCaptureBatch(items: fallbacks, needsScreenRecordingPermission: false)
        }

        let capturedImages: [String: CGImage] = await withTaskGroup(of: (String, CGImage?).self) { group in
            for item in items {
                guard let windowID = item.windowID, let scWindow = scWindowsByID[windowID] else {
                    continue
                }
                let itemID = item.id
                let scale = max(1.0, backingScaleFactor)
                group.addTask {
                    let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                    let config = SCStreamConfiguration()
                    config.width = max(1, Int(ceil(scWindow.frame.width * scale)))
                    config.height = max(1, Int(ceil(scWindow.frame.height * scale)))
                    config.scalesToFit = true
                    config.showsCursor = false
                    config.backgroundColor = .clear
                    let cgImage = try? await SCScreenshotManager.captureImage(
                        contentFilter: filter,
                        configuration: config
                    )
                    return (itemID, cgImage)
                }
            }

            var results: [String: CGImage] = [:]
            for await (itemID, cgImage) in group {
                if let cgImage {
                    results[itemID] = cgImage
                }
            }
            return results
        }

        let capturedItems = items.map { item -> CapturedMenuBarItem in
            let fallback = Self.fallbackIcon(for: item)
            if let cgImage = capturedImages[item.id] {
                let logicalSize = NSSize(
                    width: max(18, item.frame.width > 0 ? item.frame.width : 22),
                    height: max(18, item.frame.height > 0 ? item.frame.height : 22)
                )
                let nsImage = NSImage(cgImage: cgImage, size: logicalSize)
                return CapturedMenuBarItem(
                    item: item,
                    snapshot: nsImage,
                    fallbackIcon: fallback,
                    usedFallback: false
                )
            } else {
                return CapturedMenuBarItem(
                    item: item,
                    snapshot: nil,
                    fallbackIcon: fallback,
                    usedFallback: true
                )
            }
        }

        cachedItems = capturedItems
        needsScreenRecordingPermission = false
        return FloatingBarCaptureBatch(items: capturedItems, needsScreenRecordingPermission: false)
    }

    /// Immediately releases all captured frames when the Floating Bar closes.
    public func clearCache() {
        cachedItems.removeAll(keepingCapacity: false)
    }

    public static func fallbackIcon(for item: MenuBarItem) -> NSImage {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleIdentifier) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 18, height: 18)
            return icon
        }
        if let pid = item.pid,
           let running = NSRunningApplication(processIdentifier: pid),
           let bundleURL = running.bundleURL {
            let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
            icon.size = NSSize(width: 18, height: 18)
            return icon
        }
        let symbol = NSImage(systemSymbolName: "app.fill", accessibilityDescription: item.appName) ?? NSImage()
        symbol.size = NSSize(width: 18, height: 18)
        return symbol
    }
}
