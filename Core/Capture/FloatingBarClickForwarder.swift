import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Mouse button forwarded from the Floating Bar to the original menu bar item.
public enum FloatingBarMouseButton: Sendable, Equatable {
    case left
    case right
}

/// Outcome describing which forwarding strategy succeeded.
public enum ClickForwardResult: Sendable, Equatable {
    case forwardedViaAccessibility
    case forwardedViaSyntheticClick
    case failed(String)
}

/// Forwards left/right clicks from the Floating Bar to hidden third-party status items.
/// Strategy:
/// 1. Prefer Accessibility (`AXUIElementCreateApplication(pid)` -> `kAXPressAction` / `kAXShowMenuAction`).
/// 2. Fallback: save cursor position -> temporarily expand -> synthesize `CGEvent` click -> warp cursor back -> auto-collapse after menu closes.
@MainActor
public final class FloatingBarClickForwarder {
    public typealias AccessibilityTrigger = @MainActor (MenuBarItem, FloatingBarMouseButton) -> Bool
    public typealias SyntheticClickPerformer = @MainActor (CGPoint, FloatingBarMouseButton) -> Bool
    public typealias CursorLocationReader = @MainActor () -> CGPoint?
    public typealias CursorWarper = @MainActor (CGPoint) -> Void

    private let accessibilityTrigger: AccessibilityTrigger
    private let syntheticClickPerformer: SyntheticClickPerformer
    private let cursorLocationReader: CursorLocationReader
    private let cursorWarper: CursorWarper
    private let expandSettleNanoseconds: UInt64
    private var postMenuCollapseMonitor: Any?

    public init(
        accessibilityTrigger: AccessibilityTrigger? = nil,
        syntheticClickPerformer: SyntheticClickPerformer? = nil,
        cursorLocationReader: CursorLocationReader? = nil,
        cursorWarper: CursorWarper? = nil,
        expandSettleNanoseconds: UInt64 = 90_000_000
    ) {
        self.accessibilityTrigger = accessibilityTrigger ?? Self.defaultAccessibilityTrigger
        self.syntheticClickPerformer = syntheticClickPerformer ?? Self.defaultSyntheticClick
        self.cursorLocationReader = cursorLocationReader ?? { CGEvent(source: nil)?.location }
        self.cursorWarper = cursorWarper ?? { point in
            CGWarpMouseCursorPosition(point)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        self.expandSettleNanoseconds = expandSettleNanoseconds
    }

    public func forwardClick(
        on item: MenuBarItem,
        button: FloatingBarMouseButton,
        temporarilyExpand: @escaping @MainActor () -> Void,
        resolveUpdatedFrame: @escaping @MainActor () -> CGRect?,
        collapseAfterMenuClosed: @escaping @MainActor () -> Void
    ) async -> ClickForwardResult {
        // 1. Primary path: Accessibility action without disturbing mouse or menu bar layout.
        if accessibilityTrigger(item, button) {
            return .forwardedViaAccessibility
        }

        // 2. Fallback path: Save cursor -> temporarily expand -> synthesize CGEvent -> warp cursor back -> auto-collapse.
        let savedCursor = cursorLocationReader()
        temporarilyExpand()

        if expandSettleNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: expandSettleNanoseconds)
        }

        let targetFrame = resolveUpdatedFrame() ?? item.frame
        guard targetFrame.width > 0, targetFrame.height > 0 else {
            if let savedCursor {
                cursorWarper(savedCursor)
            }
            collapseAfterMenuClosed()
            return .failed("Unable to resolve on-screen bounds for \(item.appName)")
        }

        let clickPoint = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
        let didClick = syntheticClickPerformer(clickPoint, button)

        if let savedCursor {
            cursorWarper(savedCursor)
        }

        if didClick {
            armAutoCollapseAfterMenuDismissal(collapseAfterMenuClosed)
            return .forwardedViaSyntheticClick
        } else {
            collapseAfterMenuClosed()
            return .failed("Failed to synthesize CGEvent click for \(item.appName)")
        }
    }

    private func armAutoCollapseAfterMenuDismissal(_ collapseHandler: @escaping @MainActor () -> Void) {
        if let existing = postMenuCollapseMonitor {
            NSEvent.removeMonitor(existing)
            postMenuCollapseMonitor = nil
        }

        // Collapse once the user clicks to dismiss the opened menu or presses Escape.
        postMenuCollapseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                if let monitor = self?.postMenuCollapseMonitor {
                    NSEvent.removeMonitor(monitor)
                    self?.postMenuCollapseMonitor = nil
                }
                // Brief grace period so the clicked menu item action completes cleanly before collapsing.
                try? await Task.sleep(nanoseconds: 250_000_000)
                collapseHandler()
            }
        }
    }

    // MARK: - Default Live Implementations

    public static func defaultAccessibilityTrigger(
        item: MenuBarItem,
        button: FloatingBarMouseButton
    ) -> Bool {
        guard AXIsProcessTrusted(), let pid = item.pid else {
            return false
        }

        let appElement = AXUIElementCreateApplication(pid)
        var extrasBarRef: CFTypeRef?
        let barStatus = AXUIElementCopyAttributeValue(
            appElement,
            kAXExtrasMenuBarAttribute as CFString,
            &extrasBarRef
        )
        guard barStatus == .success, let extrasBarRef else {
            return false
        }

        let extrasBar = extrasBarRef as! AXUIElement
        var childrenRef: CFTypeRef?
        let childrenStatus = AXUIElementCopyAttributeValue(
            extrasBar,
            kAXChildrenAttribute as CFString,
            &childrenRef
        )
        guard childrenStatus == .success,
              let children = childrenRef as? [AXUIElement],
              !children.isEmpty else {
            return false
        }

        let matchedElement = bestMatchingElement(in: children, for: item) ?? children[0]
        let preferredActions: [String] = button == .right
            ? [kAXShowMenuAction as String, kAXPressAction as String]
            : [kAXPressAction as String, kAXShowMenuAction as String]

        for action in preferredActions {
            if AXUIElementPerformAction(matchedElement, action as CFString) == .success {
                return true
            }
        }
        return false
    }

    private static func bestMatchingElement(
        in elements: [AXUIElement],
        for item: MenuBarItem
    ) -> AXUIElement? {
        guard item.frame.width > 0 else {
            return elements.first
        }

        var bestElement: AXUIElement?
        var smallestDistance = CGFloat.greatestFiniteMagnitude

        for element in elements {
            var posRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
                  let posVal = posRef else {
                continue
            }
            var point = CGPoint.zero
            if AXValueGetValue(posVal as! AXValue, .cgPoint, &point) {
                let distance = hypot(point.x - item.frame.minX, point.y - item.frame.minY)
                if distance < smallestDistance {
                    smallestDistance = distance
                    bestElement = element
                }
            }
        }
        return bestElement
    }

    public static func defaultSyntheticClick(
        at point: CGPoint,
        button: FloatingBarMouseButton
    ) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        let downType: CGEventType = button == .right ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = button == .right ? .rightMouseUp : .leftMouseUp
        let mouseButton: CGMouseButton = button == .right ? .right : .left

        guard let downEvent = CGEvent(
            mouseEventSource: source,
            mouseType: downType,
            mouseCursorPosition: point,
            mouseButton: mouseButton
        ),
        let upEvent = CGEvent(
            mouseEventSource: source,
            mouseType: upType,
            mouseCursorPosition: point,
            mouseButton: mouseButton
        ) else {
            return false
        }

        downEvent.post(tap: .cghidEventTap)
        upEvent.post(tap: .cghidEventTap)
        return true
    }
}
