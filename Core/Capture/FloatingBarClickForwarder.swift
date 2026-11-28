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
    case cancelled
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
    public typealias GlobalMonitorInstaller = @MainActor (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> Any?
    public typealias GlobalMonitorRemover = @Sendable (Any) -> Void

    private let accessibilityTrigger: AccessibilityTrigger
    private let syntheticClickPerformer: SyntheticClickPerformer
    private let cursorLocationReader: CursorLocationReader
    private let cursorWarper: CursorWarper
    private let monitorInstaller: GlobalMonitorInstaller
    private let monitorRemover: GlobalMonitorRemover
    private let expandSettleNanoseconds: UInt64
    private let collapseGraceNanoseconds: UInt64

    nonisolated(unsafe) private var postMenuCollapseMonitor: Any?
    nonisolated(unsafe) private var pendingCollapseTask: Task<Void, Never>?
    nonisolated(unsafe) private var activeForwardTask: Task<ClickForwardResult, Never>?
    private var forwardGeneration: UInt64 = 0
    private var pendingCollapseOnCancel: (@MainActor () -> Void)?

    public init(
        accessibilityTrigger: AccessibilityTrigger? = nil,
        syntheticClickPerformer: SyntheticClickPerformer? = nil,
        cursorLocationReader: CursorLocationReader? = nil,
        cursorWarper: CursorWarper? = nil,
        monitorInstaller: GlobalMonitorInstaller? = nil,
        monitorRemover: GlobalMonitorRemover? = nil,
        expandSettleNanoseconds: UInt64 = 90_000_000,
        collapseGraceNanoseconds: UInt64 = 250_000_000
    ) {
        self.accessibilityTrigger = accessibilityTrigger ?? Self.defaultAccessibilityTrigger
        self.syntheticClickPerformer = syntheticClickPerformer ?? Self.defaultSyntheticClick
        self.cursorLocationReader = cursorLocationReader ?? { CGEvent(source: nil)?.location }
        self.cursorWarper = cursorWarper ?? { point in
            CGWarpMouseCursorPosition(point)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        self.monitorInstaller = monitorInstaller ?? { mask, handler in
            NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler)
        }
        self.monitorRemover = monitorRemover ?? { monitor in
            NSEvent.removeMonitor(monitor)
        }
        self.expandSettleNanoseconds = expandSettleNanoseconds
        self.collapseGraceNanoseconds = collapseGraceNanoseconds
    }

    deinit {
        if let monitor = postMenuCollapseMonitor {
            monitorRemover(monitor)
            postMenuCollapseMonitor = nil
        }
        pendingCollapseTask?.cancel()
        activeForwardTask?.cancel()
    }

    /// Returns `true` if the given global event should dismiss the opened status menu and re-collapse Barveil.
    /// Only left/right mouse clicks or the Escape key (`keyCode == 53`) trigger collapse.
    public nonisolated static func shouldTriggerMenuDismissCollapse(
        eventType: NSEvent.EventType,
        keyCode: UInt16
    ) -> Bool {
        switch eventType {
        case .leftMouseDown, .rightMouseDown:
            return true
        case .keyDown:
            return keyCode == 53
        default:
            return false
        }
    }

    public func cancelPendingActions() {
        activeForwardTask?.cancel()
        activeForwardTask = nil
        disarmAutoCollapseMonitor()
        if let pendingCollapse = pendingCollapseOnCancel {
            pendingCollapseOnCancel = nil
            pendingCollapse()
        }
    }

    public func forwardClick(
        on item: MenuBarItem,
        button: FloatingBarMouseButton,
        temporarilyExpand: @escaping @MainActor () -> Void,
        resolveUpdatedFrame: @escaping @MainActor () -> CGRect?,
        collapseAfterMenuClosed: @escaping @MainActor () -> Void
    ) async -> ClickForwardResult {
        // Cancel any previous in-flight click forward or armed collapse monitor before starting a new one.
        activeForwardTask?.cancel()
        disarmAutoCollapseMonitor()

        forwardGeneration &+= 1
        let generation = forwardGeneration

        let task = Task { @MainActor [weak self] () -> ClickForwardResult in
            guard let self, !Task.isCancelled else { return .cancelled }

            // 1. Primary path: Accessibility action without disturbing mouse or menu bar layout.
            if self.accessibilityTrigger(item, button) {
                if let priorCollapse = self.pendingCollapseOnCancel {
                    self.pendingCollapseOnCancel = nil
                    priorCollapse()
                }
                return .forwardedViaAccessibility
            }

            guard !Task.isCancelled else { return .cancelled }

            // 2. Fallback path: Save cursor -> temporarily expand -> synthesize CGEvent -> warp cursor back -> auto-collapse.
            let savedCursor = self.cursorLocationReader()
            self.pendingCollapseOnCancel = collapseAfterMenuClosed
            temporarilyExpand()

            if self.expandSettleNanoseconds > 0 {
                do {
                    try await Task.sleep(nanoseconds: self.expandSettleNanoseconds)
                } catch {
                    if let savedCursor {
                        self.cursorWarper(savedCursor)
                    }
                    return .cancelled
                }
            }

            guard !Task.isCancelled, self.forwardGeneration == generation else {
                if let savedCursor {
                    self.cursorWarper(savedCursor)
                }
                return .cancelled
            }

            let targetFrame = resolveUpdatedFrame() ?? item.frame
            guard targetFrame.width > 0, targetFrame.height > 0 else {
                if let savedCursor {
                    self.cursorWarper(savedCursor)
                }
                self.pendingCollapseOnCancel = nil
                collapseAfterMenuClosed()
                return .failed("Unable to resolve on-screen bounds for \(item.appName)")
            }

            let clickPoint = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
            let didClick = self.syntheticClickPerformer(clickPoint, button)

            if let savedCursor {
                self.cursorWarper(savedCursor)
            }

            if didClick {
                self.pendingCollapseOnCancel = nil
                self.armAutoCollapseAfterMenuDismissal(collapseAfterMenuClosed)
                return .forwardedViaSyntheticClick
            } else {
                self.pendingCollapseOnCancel = nil
                collapseAfterMenuClosed()
                return .failed("Failed to synthesize CGEvent click for \(item.appName)")
            }
        }

        activeForwardTask = task
        let result = await task.value
        if forwardGeneration == generation {
            activeForwardTask = nil
        }
        return result
    }

    private func disarmAutoCollapseMonitor() {
        if let existing = postMenuCollapseMonitor {
            monitorRemover(existing)
            postMenuCollapseMonitor = nil
        }
        pendingCollapseTask?.cancel()
        pendingCollapseTask = nil
    }

    private func armAutoCollapseAfterMenuDismissal(_ collapseHandler: @escaping @MainActor () -> Void) {
        disarmAutoCollapseMonitor()

        var didTrigger = false
        let remover = self.monitorRemover
        let graceNanoseconds = self.collapseGraceNanoseconds

        // Collapse once the user clicks to dismiss the opened menu or presses Escape (keyCode 53).
        postMenuCollapseMonitor = monitorInstaller([.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard Self.shouldTriggerMenuDismissCollapse(eventType: event.type, keyCode: event.keyCode) else {
                return
            }
            guard !didTrigger else { return }
            didTrigger = true

            // Synchronously remove and nil out the monitor immediately so rapid follow-up events cannot re-trigger.
            if let self, let monitor = self.postMenuCollapseMonitor {
                self.postMenuCollapseMonitor = nil
                remover(monitor)
            }

            guard let self else { return }
            self.pendingCollapseTask?.cancel()
            self.pendingCollapseTask = Task { @MainActor [weak self] in
                do {
                    if graceNanoseconds > 0 {
                        // Brief grace period so the clicked menu item action completes cleanly before collapsing.
                        try await Task.sleep(nanoseconds: graceNanoseconds)
                    }
                    guard !Task.isCancelled else { return }
                    self?.pendingCollapseTask = nil
                    collapseHandler()
                } catch {
                    return
                }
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
        guard barStatus == .success,
              let extrasBarRef,
              CFGetTypeID(extrasBarRef) == AXUIElementGetTypeID() else {
            return false
        }

        let extrasBar = unsafeBitCast(extrasBarRef, to: AXUIElement.self)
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
                  let posVal = posRef,
                  CFGetTypeID(posVal) == AXValueGetTypeID() else {
                continue
            }
            let axValue = unsafeBitCast(posVal, to: AXValue.self)
            var point = CGPoint.zero
            if AXValueGetValue(axValue, .cgPoint, &point) {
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
