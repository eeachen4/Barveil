import AppKit
import ApplicationServices
import Foundation

/// Result of dispatching a left-click from a proxy status item.
public enum EventForwardOutcome: Equatable, Sendable {
    case forwardedViaAccessibility
    case activatedApp
    case openedURL(URL)
    case appNotRunning
    case failed(String)
}

/// Executes configured left-click behaviors for proxy icons and constructs their right-click context menus.
@MainActor
public final class EventForwarder {
    public typealias AccessibilityActionHandler = @MainActor (pid_t) -> Bool
    public typealias AppActivationHandler = @MainActor (String) -> Bool
    public typealias URLOpenHandler = @MainActor (URL) -> Bool
    public typealias RunningPIDProvider = @MainActor (String) -> pid_t?

    private let accessibilityActionHandler: AccessibilityActionHandler
    private let appActivationHandler: AppActivationHandler
    private let urlOpenHandler: URLOpenHandler
    private let runningPIDProvider: RunningPIDProvider

    public init(
        accessibilityActionHandler: AccessibilityActionHandler? = nil,
        appActivationHandler: AppActivationHandler? = nil,
        urlOpenHandler: URLOpenHandler? = nil,
        runningPIDProvider: RunningPIDProvider? = nil
    ) {
        self.accessibilityActionHandler = accessibilityActionHandler ?? Self.defaultTriggerOriginalStatusItem
        self.appActivationHandler = appActivationHandler ?? Self.defaultActivateApp
        self.urlOpenHandler = urlOpenHandler ?? { NSWorkspace.shared.open($0) }
        self.runningPIDProvider = runningPIDProvider ?? { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
        }
    }

    /// Dispatches a left-click according to `config.clickAction`.
    /// For `.forwardToOriginal`, prefers Accessibility (`AXUIElement`) and degrades gracefully to activating the app.
    @discardableResult
    public func handleLeftClick(for config: ProxyIconConfig) -> EventForwardOutcome {
        switch config.clickAction {
        case .forwardToOriginal:
            if let pid = runningPIDProvider(config.targetBundleID),
               accessibilityActionHandler(pid) {
                return .forwardedViaAccessibility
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

    public static func defaultTriggerOriginalStatusItem(pid: pid_t) -> Bool {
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
              let firstItem = children.first else {
            return false
        }

        if AXUIElementPerformAction(firstItem, kAXPressAction as CFString) == .success {
            return true
        }
        if AXUIElementPerformAction(firstItem, kAXShowMenuAction as CFString) == .success {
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
}
