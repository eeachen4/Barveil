import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Result of dispatching a left-click from a proxy status item.
public enum EventForwardOutcome: Equatable, Sendable {
    case forwardedViaAccessibility
    case forwardedViaSyntheticClick
    case activatedApp
    case openedURL(URL)
    case ignoredReentrantClick
    case appNotRunning
    case failed(String)
}

/// Metadata for an `AXExtrasMenuBar` child item used for deterministic multi-icon matching.
public struct ExtrasMenuBarItemCandidate: Equatable, Sendable {
    public let index: Int
    public let title: String?
    public let description: String?
    public let help: String?

    public init(index: Int, title: String? = nil, description: String? = nil, help: String? = nil) {
        self.index = index
        self.title = title
        self.description = description
        self.help = help
    }
}

/// Executes configured left-click behaviors for proxy icons and constructs their right-click context menus.
@MainActor
public final class EventForwarder {
    public typealias AccessibilityActionHandler = @MainActor (pid_t, ProxyIconConfig) -> Bool
    public typealias SyntheticClickFallbackHandler = @MainActor (ProxyIconConfig) async -> Bool
    public typealias AppActivationHandler = @MainActor (String) -> Bool
    public typealias URLOpenHandler = @MainActor (URL) -> Bool
    public typealias RunningPIDProvider = @MainActor (String) -> pid_t?

    public private(set) var isForwardingProxyClick: Bool = false

    private let accessibilityActionHandler: AccessibilityActionHandler
    private var syntheticClickFallbackHandler: SyntheticClickFallbackHandler
    private let appActivationHandler: AppActivationHandler
    private let urlOpenHandler: URLOpenHandler
    private let runningPIDProvider: RunningPIDProvider
    nonisolated(unsafe) private var postSyntheticCollapseMonitor: Any?
    nonisolated(unsafe) private var pendingCollapseTask: Task<Void, Never>?

    public init(
        accessibilityActionHandler: AccessibilityActionHandler? = nil,
        syntheticClickFallbackHandler: SyntheticClickFallbackHandler? = nil,
        appActivationHandler: AppActivationHandler? = nil,
        urlOpenHandler: URLOpenHandler? = nil,
        runningPIDProvider: RunningPIDProvider? = nil
    ) {
        self.accessibilityActionHandler = accessibilityActionHandler ?? Self.defaultTriggerOriginalStatusItem
        self.syntheticClickFallbackHandler = syntheticClickFallbackHandler ?? { _ in false }
        self.appActivationHandler = appActivationHandler ?? Self.defaultActivateApp
        self.urlOpenHandler = urlOpenHandler ?? { NSWorkspace.shared.open($0) }
        self.runningPIDProvider = runningPIDProvider ?? { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
        }
    }

    deinit {
        if let monitor = postSyntheticCollapseMonitor {
            NSEvent.removeMonitor(monitor)
            postSyntheticCollapseMonitor = nil
        }
        pendingCollapseTask?.cancel()
    }

    /// Configures the intermediate async fallback layer ("temporarily expand -> await settle -> locate original bounds ->
    /// synthesize CGEvent click -> warp cursor back -> collapse after menu dismissal")
    /// used when `AXExtrasMenuBar` is unavailable or fails (common on macOS 26+ remote proxies and Electron apps).
    public func configureSyntheticClickFallback(
        temporarilyExpand: @escaping @MainActor () -> Bool,
        locateTargetFrame: @escaping @MainActor (ProxyIconConfig) -> CGRect?,
        collapseAfterMenuClosed: @escaping @MainActor () -> Void,
        expandSettleNanoseconds: UInt64 = 60_000_000,
        syntheticClickPerformer: @escaping @MainActor (CGPoint) -> Bool = { point in
            FloatingBarClickForwarder.defaultSyntheticClick(at: point, button: .left)
        },
        cursorLocationReader: @escaping @MainActor () -> CGPoint? = { CGEvent(source: nil)?.location },
        cursorWarper: @escaping @MainActor (CGPoint) -> Void = { point in
            CGWarpMouseCursorPosition(point)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    ) {
        self.syntheticClickFallbackHandler = { [weak self] config in
            guard let self else { return false }
            self.disarmCollapseMonitor()

            let savedCursor = cursorLocationReader()
            let didExpand = temporarilyExpand()
            var needsRollbackCollapse = didExpand

            defer {
                if needsRollbackCollapse {
                    collapseAfterMenuClosed()
                }
            }

            if didExpand, expandSettleNanoseconds > 0 {
                do {
                    try await Task.sleep(nanoseconds: expandSettleNanoseconds)
                } catch {
                    if let savedCursor {
                        cursorWarper(savedCursor)
                    }
                    return false
                }
            }

            guard !Task.isCancelled else {
                if let savedCursor {
                    cursorWarper(savedCursor)
                }
                return false
            }

            guard let targetFrame = locateTargetFrame(config),
                  targetFrame.width > 0,
                  targetFrame.height > 0 else {
                if let savedCursor {
                    cursorWarper(savedCursor)
                }
                return false
            }

            let clickPoint = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
            let didClick = syntheticClickPerformer(clickPoint)
            if let savedCursor {
                cursorWarper(savedCursor)
            }

            if didClick {
                needsRollbackCollapse = false
                if didExpand {
                    self.armCollapseAfterMenuDismissal(collapseAfterMenuClosed)
                }
                return true
            } else {
                return false
            }
        }
    }

    /// Dispatches a left-click according to `config.clickAction` with re-entrancy protection.
    /// For `.forwardToOriginal`:
    /// 1. Prefer Accessibility (`AXUIElement` with exact title/index matching).
    /// 2. Intermediate fallback: temporarily expand -> async settle -> locate original icon -> synthesize `CGEvent` click -> warp cursor back.
    /// 3. Final fallback: `NSRunningApplication.activate()`.
    @discardableResult
    public func handleLeftClick(for config: ProxyIconConfig) async -> EventForwardOutcome {
        guard !isForwardingProxyClick else {
            return .ignoredReentrantClick
        }
        isForwardingProxyClick = true
        defer { isForwardingProxyClick = false }

        switch config.clickAction {
        case .forwardToOriginal:
            if let pid = runningPIDProvider(config.targetBundleID),
               accessibilityActionHandler(pid, config) {
                return .forwardedViaAccessibility
            }
            if await syntheticClickFallbackHandler(config) {
                return .forwardedViaSyntheticClick
            }
            if appActivationHandler(config.targetBundleID) {
                return .activatedApp
            }
            return .appNotRunning

        case .activateApp:
            return appActivationHandler(config.targetBundleID) ? .activatedApp : .appNotRunning

        case .openURL(let rawURL):
            guard let url = URL(string: rawURL), url.scheme != nil else {
                return .failed("Invalid URL: \(rawURL)")
            }
            return urlOpenHandler(url) ? .openedURL(url) : .failed("Failed to open URL: \(rawURL)")
        }
    }

    /// Pure selection priority for matching one child among multiple `AXExtrasMenuBar` status items:
    /// 1. Exact case-insensitive match on `title` / `description` / `help` when `targetTitle` is provided.
    /// 2. Substring case-insensitive match on `title` / `description` / `help` when `targetTitle` is provided.
    /// 3. Valid `targetIndex` when specified.
    /// 4. Fallback to first child (`0`) if available.
    public nonisolated static func selectMatchingChildIndex(
        in candidates: [ExtrasMenuBarItemCandidate],
        targetTitle: String?,
        targetIndex: Int?
    ) -> Int? {
        guard !candidates.isEmpty else { return nil }

        if let rawTitle = targetTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty {
            // Exact case-insensitive match first.
            if let exact = candidates.first(where: { candidate in
                [candidate.title, candidate.description, candidate.help]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .contains { $0.caseInsensitiveCompare(rawTitle) == .orderedSame }
            }) {
                return exact.index
            }
            // Partial case-insensitive match second.
            if let partial = candidates.first(where: { candidate in
                [candidate.title, candidate.description, candidate.help]
                    .compactMap { $0 }
                    .contains { $0.localizedCaseInsensitiveContains(rawTitle) }
            }) {
                return partial.index
            }
        }

        if let targetIndex, candidates.indices.contains(targetIndex) {
            return candidates[targetIndex].index
        }

        return candidates.first?.index
    }

    /// Builds the right-click quick action menu for a proxy status item.
    public func makeContextMenu(
        for config: ProxyIconConfig,
        target: AnyObject,
        changeIconAction: Selector,
        restoreOriginalAction: Selector,
        openSettingsAction: Selector
    ) -> NSMenu {
        let menu = NSMenu()
        let appLabel = config.targetAppName ?? config.targetBundleID

        let header = NSMenuItem(title: appLabel, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let changeItem = NSMenuItem(title: "Change Icon…", action: changeIconAction, keyEquivalent: "")
        changeItem.target = target
        changeItem.representedObject = config.id
        menu.addItem(changeItem)

        let restoreItem = NSMenuItem(title: "Restore Original Icon", action: restoreOriginalAction, keyEquivalent: "")
        restoreItem.target = target
        restoreItem.representedObject = config.id
        menu.addItem(restoreItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Barveil Settings…", action: openSettingsAction, keyEquivalent: ",")
        settingsItem.target = target
        menu.addItem(settingsItem)

        return menu
    }

    // MARK: - Default System Implementations

    public static func defaultTriggerOriginalStatusItem(pid: pid_t, config: ProxyIconConfig) -> Bool {
        guard AXIsProcessTrusted() else {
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

        let candidates: [ExtrasMenuBarItemCandidate] = children.enumerated().map { idx, element in
            ExtrasMenuBarItemCandidate(
                index: idx,
                title: copyStringAttribute(kAXTitleAttribute, from: element),
                description: copyStringAttribute(kAXDescriptionAttribute, from: element),
                help: copyStringAttribute(kAXHelpAttribute, from: element)
            )
        }

        guard let matchedIdx = selectMatchingChildIndex(
            in: candidates,
            targetTitle: config.targetItemTitle,
            targetIndex: config.targetItemIndex
        ),
        children.indices.contains(matchedIdx) else {
            return false
        }

        let matchedElement = children[matchedIdx]
        if AXUIElementPerformAction(matchedElement, kAXPressAction as CFString) == .success {
            return true
        }
        if AXUIElementPerformAction(matchedElement, kAXShowMenuAction as CFString) == .success {
            return true
        }
        return false
    }

    public static func defaultActivateApp(bundleIdentifier: String) -> Bool {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
            return app.activate(options: [.activateAllWindows])
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration, completionHandler: nil)
            return true
        }
        return false
    }

    private static func copyStringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &valueRef) == .success else {
            return nil
        }
        return valueRef as? String
    }

    private func disarmCollapseMonitor() {
        if let existing = postSyntheticCollapseMonitor {
            NSEvent.removeMonitor(existing)
            postSyntheticCollapseMonitor = nil
        }
        pendingCollapseTask?.cancel()
        pendingCollapseTask = nil
    }

    private func armCollapseAfterMenuDismissal(_ collapseHandler: @escaping @MainActor () -> Void) {
        disarmCollapseMonitor()

        var didTrigger = false
        postSyntheticCollapseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard FloatingBarClickForwarder.shouldTriggerMenuDismissCollapse(
                eventType: event.type,
                keyCode: event.keyCode
            ) else {
                return
            }
            guard !didTrigger else { return }
            didTrigger = true

            if let self, let monitor = self.postSyntheticCollapseMonitor {
                self.postSyntheticCollapseMonitor = nil
                NSEvent.removeMonitor(monitor)
            }

            guard let self else { return }
            self.pendingCollapseTask?.cancel()
            self.pendingCollapseTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    self?.pendingCollapseTask = nil
                    collapseHandler()
                } catch {
                    return
                }
            }
        }
    }
}
