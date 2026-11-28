import AppKit
import ApplicationServices
import Combine
import Foundation

/// Simplified activation policy used by `LegacyMenuBarEngine`'s fallback candidate filter.
public enum FallbackAppPolicy: Equatable, Sendable {
    case regular
    case accessory
    case other

    public init(activationPolicy: NSApplication.ActivationPolicy) {
        switch activationPolicy {
        case .regular:
            self = .regular
        case .accessory:
            self = .accessory
        case .prohibited:
            self = .other
        @unknown default:
            self = .other
        }
    }
}

/// Snapshot of a running application inspected during Legacy menu bar fallback scanning.
public struct RunningAppCandidate: Equatable, Sendable {
    public let pid: pid_t
    public let bundleIdentifier: String
    public let appName: String
    public let policy: FallbackAppPolicy
    public let bundlePath: String?

    public init(
        pid: pid_t,
        bundleIdentifier: String,
        appName: String,
        policy: FallbackAppPolicy,
        bundlePath: String? = nil
    ) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.policy = policy
        self.bundlePath = bundlePath
    }
}

/// Menu bar management engine for macOS 14 through macOS 26.
/// Uses dual `NSStatusItem` push-hiding (`toggleItem` + `separatorItem`),
/// automatic collapse when leaving the menu bar, multi-screen notch detection,
/// global `⌃⌥H` hotkey support, and guaranteed exit restoration.
@MainActor
public final class LegacyMenuBarEngine: NSObject, MenuBarEngine, ObservableObject {
    public let engineKind: EngineKind = .legacy
    public var supportsFloatingBar: Bool { true }

    @Published public private(set) var isHidden: Bool = false

    public private(set) var stateMachine: LegacyHidingStateMachine
    public var expandMode: ExpandMode = .inline {
        didSet {
            if isStarted, expandMode == .floatingBar, !stateMachine.isHidden, !stateMachine.isSuspendedForExternalDisplay {
                try? setHidden(true)
            }
        }
    }
    public var hotkeyDescriptor: HotkeyDescriptor = .defaultToggle {
        didSet {
            if isStarted {
                registerGlobalHotkey()
            }
        }
    }

    public var autoCollapseEnabled: Bool {
        get { stateMachine.autoCollapseEnabled }
        set {
            stateMachine.autoCollapseEnabled = newValue
            if !newValue { cancelAutoCollapseTimer() }
        }
    }

    public var autoCollapseDelay: TimeInterval {
        get { stateMachine.autoCollapseDelay }
        set { stateMachine.autoCollapseDelay = max(0.5, newValue) }
    }

    public var autoExpandOnExternalDisplay: Bool {
        get { stateMachine.autoExpandOnExternalDisplay }
        set {
            stateMachine.autoExpandOnExternalDisplay = newValue
            evaluateCurrentScreenNotch()
        }
    }

    /// Invoked when the user selects Settings from the Barveil status item menu.
    public var onOpenSettings: (() -> Void)?

    /// Invoked when the user clicks the toggle button or presses the hotkey while in `.floatingBar` mode.
    /// Return `true` if the floating bar handled the toggle interaction.
    public var onFloatingBarToggle: (() -> Bool)?

    private var toggleItem: NSStatusItem?
    private var separatorItem: NSStatusItem?
    private let preferencesStore: PreferencesStore?
    private let hotkeyManager = GlobalHotkeyManager()
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var autoCollapseTask: Task<Void, Never>?
    private var isStarted: Bool = false

    public init(
        stateMachine: LegacyHidingStateMachine = LegacyHidingStateMachine(),
        preferencesStore: PreferencesStore? = nil
    ) {
        self.stateMachine = stateMachine
        self.preferencesStore = preferencesStore
        self.isHidden = stateMachine.isHidden
        super.init()
    }

    /// Screen frame of `toggleItem`'s button window in AppKit screen coordinates (bottom-left origin).
    public var toggleButtonScreenFrame: CGRect? {
        toggleItem?.button?.window?.frame
    }

    /// Live light/dark appearance of the macOS menu bar hosting `toggleItem`.
    public var menuBarAppearance: NSAppearance? {
        toggleItem?.button?.effectiveAppearance
    }

    /// Screen frame of `separatorItem`'s button window in AppKit screen coordinates (bottom-left origin).
    public var separatorScreenFrame: CGRect? {
        separatorItem?.button?.window?.frame
    }

    /// Window number of `separatorItem`, parsed via the unified `MenuBarWindowScanner.parseWindowID` helper
    /// to safely handle macOS 26+ 64-bit synthetic remote status item window numbers.
    public var separatorWindowID: CGWindowID? {
        guard let windowNumber = separatorItem?.button?.window?.windowNumber else {
            return nil
        }
        return MenuBarWindowScanner.parseWindowID(fromWindowNumber: windowNumber)
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        setupStatusItems()
        installMouseMonitors()
        installScreenObserver()
        registerGlobalHotkey()
        evaluateCurrentScreenNotch()
        applyVisualState()
    }

    public func fetchItems() async throws -> [MenuBarItem] {
        let scanner = MenuBarWindowScanner()
        var excluded: Set<CGWindowID> = []
        if let sepID = separatorWindowID {
            excluded.insert(sepID)
        }
        let separatorBoundaryX = separatorScreenFrame.map { isHidden ? $0.maxX : $0.minX }
        let scanned = scanner.scanAllItems(
            separatorMinX: separatorBoundaryX,
            excludedWindowIDs: excluded
        )

        // On macOS 14-15, third-party status items expose their own app owner/bundleID.
        // On macOS 26+, Control Center proxies status items under com.apple.controlcenter;
        // in that case, avoid dumping every running regular/accessory app into `.visible`.
        // Prefer verifying `kAXExtrasMenuBarAttribute` via Accessibility, or filter against
        // the historical known menu-bar whitelist while preserving saved section states.
        let nonControlCenterScanned = scanned.filter { $0.bundleIdentifier != "com.apple.controlcenter" }
        if !nonControlCenterScanned.isEmpty {
            preferencesStore?.recordKnownMenuBarBundleIDs(nonControlCenterScanned.map(\.bundleIdentifier))
            return scanned
        }

        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.barveil.app"
        let candidates: [RunningAppCandidate] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { return nil }
            return RunningAppCandidate(
                pid: app.processIdentifier,
                bundleIdentifier: bundleID,
                appName: app.localizedName ?? bundleID,
                policy: FallbackAppPolicy(activationPolicy: app.activationPolicy),
                bundlePath: app.bundleURL?.path
            )
        }

        let isAccessibilityTrusted = AXIsProcessTrusted()
        let savedSections = preferencesStore?.preferences.itemSections ?? [:]
        let knownBundleIDs = Set(preferencesStore?.preferences.knownMenuBarBundleIDs ?? [])
        let proxyBundleIDs = Set(preferencesStore?.preferences.proxyIcons.map(\.targetBundleID) ?? [])

        let filtered = Self.filterFallbackMenuBarApps(
            candidates: candidates,
            ownBundleID: ownBundleID,
            isAccessibilityTrusted: isAccessibilityTrusted,
            hasExtrasMenuBar: Self.hasExtrasMenuBarItems(pid:),
            knownMenuBarBundleIDs: knownBundleIDs,
            savedSections: savedSections,
            proxyTargetBundleIDs: proxyBundleIDs
        )

        if isAccessibilityTrusted, !filtered.isEmpty {
            preferencesStore?.recordKnownMenuBarBundleIDs(filtered.map(\.bundleIdentifier))
        }

        return filtered
    }

    /// Checks whether a running application currently exposes at least one child inside `kAXExtrasMenuBarAttribute`.
    public static func hasExtrasMenuBarItems(pid: pid_t) -> Bool {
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
              let children = childrenRef as? [AXUIElement] else {
            return false
        }
        return !children.isEmpty
    }

    /// Pure, unit-testable fallback filter used when `MenuBarWindowScanner` returns no non-ControlCenter windows.
    /// - When Accessibility is trusted: keeps apps confirmed to have `kAXExtrasMenuBarAttribute` children
    ///   (falling back to the historical whitelist only if zero apps expose AX extras, e.g. remote-proxied items).
    /// - When Accessibility is unavailable: filters strictly against the historical menu-bar whitelist
    ///   (`knownMenuBarBundleIDs ∪ savedSections.keys ∪ proxyTargetBundleIDs`) instead of dumping all running apps.
    /// - Always preserves each app's saved `.visible`/`.hidden`/`.alwaysHidden` section.
    public nonisolated static func filterFallbackMenuBarApps(
        candidates: [RunningAppCandidate],
        ownBundleID: String,
        isAccessibilityTrusted: Bool,
        hasExtrasMenuBar: (pid_t) -> Bool,
        knownMenuBarBundleIDs: Set<String>,
        savedSections: [String: MenuBarSection],
        proxyTargetBundleIDs: Set<String> = []
    ) -> [MenuBarItem] {
        var seenBundleIDs: Set<String> = []
        let eligible: [RunningAppCandidate] = candidates.filter { app in
            guard !app.bundleIdentifier.isEmpty, app.bundleIdentifier != ownBundleID else { return false }
            guard app.policy == .accessory || app.policy == .regular else { return false }
            if let bundlePath = app.bundlePath, bundlePath.hasPrefix("/System/Library/") {
                return false
            }
            return seenBundleIDs.insert(app.bundleIdentifier).inserted
        }

        let historicalWhitelist = knownMenuBarBundleIDs
            .union(savedSections.keys)
            .union(proxyTargetBundleIDs)

        let selected: [RunningAppCandidate]
        if isAccessibilityTrusted {
            let axConfirmed = eligible.filter { hasExtrasMenuBar($0.pid) }
            if !axConfirmed.isEmpty {
                selected = axConfirmed
            } else {
                selected = eligible.filter { historicalWhitelist.contains($0.bundleIdentifier) }
            }
        } else {
            selected = eligible.filter { historicalWhitelist.contains($0.bundleIdentifier) }
        }

        return selected
            .map { app in
                MenuBarItem(
                    id: app.bundleIdentifier,
                    bundleIdentifier: app.bundleIdentifier,
                    appName: app.appName,
                    section: savedSections[app.bundleIdentifier] ?? .visible,
                    windowID: nil,
                    frame: .zero,
                    pid: app.pid
                )
            }
            .sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    public func setHidden(_ hidden: Bool) throws {
        stateMachine.setHidden(hidden)
        isHidden = stateMachine.isHidden
        cancelAutoCollapseTimer()
        applyVisualState()
    }

    public func toggleHidden() throws {
        if expandMode == .floatingBar, let onFloatingBarToggle, onFloatingBarToggle() {
            return
        }
        let nextHidden = stateMachine.toggle()
        isHidden = nextHidden
        cancelAutoCollapseTimer()
        applyVisualState()
    }

    public func restoreAllOnExit() {
        cancelAutoCollapseTimer()
        stateMachine.restoreAllOnExit()
        isHidden = false

        // Always restore separator length so hidden items are never left stranded off-screen.
        separatorItem?.length = LegacyHidingStateMachine.expandedSeparatorLength
        updateToggleButtonImage()

        hotkeyManager.unregister()
        removeMouseMonitors()
        removeScreenObserver()
        isStarted = false
    }

    // MARK: - Status Items

    private func setupStatusItems() {
        // Register sensible initial preferred positions (distance from right edge) so first-time launch
        // places toggle & separator visibly to the right of a MacBook Pro notch even on crowded menu bars.
        // User ⌘-drag repositioning immediately overrides these defaults via autosaveName.
        UserDefaults.standard.register(defaults: [
            "NSStatusItem Preferred Position com.barveil.app.toggle": 220.0,
            "NSStatusItem Preferred Position com.barveil.app.separator": 260.0
        ])

        // Create toggleItem first so separatorItem appears to its left by default.
        let toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        toggle.autosaveName = "com.barveil.app.toggle"
        if let button = toggle.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Barveil (Left-click: Toggle, Right-click: Menu)"
        }
        self.toggleItem = toggle

        let separator = NSStatusBar.system.statusItem(withLength: stateMachine.separatorLength)
        separator.autosaveName = "com.barveil.app.separator"
        if let button = separator.button {
            button.isEnabled = false
            button.toolTip = "Hold ⌘ and drag icons to the left of this divider to hide them"
        }
        self.separatorItem = separator
    }

    private func applyVisualState() {
        separatorItem?.length = stateMachine.separatorLength
        if let sepButton = separatorItem?.button {
            if stateMachine.isHidden {
                sepButton.image = nil
                sepButton.title = ""
            } else {
                let image = NSImage(systemSymbolName: "line.diagonal", accessibilityDescription: "Barveil Divider")
                    ?? NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Barveil Divider")
                image?.isTemplate = true
                sepButton.image = image
                sepButton.alphaValue = 0.55
            }
        }
        updateToggleButtonImage()
    }

    private func updateToggleButtonImage() {
        guard let button = toggleItem?.button else { return }
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: stateMachine.toggleSymbolName, accessibilityDescription: "Toggle Barveil")?
            .withSymbolConfiguration(symbolConfig)
        image?.isTemplate = true
        button.image = image
    }

    @objc
    private func handleToggleClick(_ sender: Any?) {
        let currentEvent = NSApp.currentEvent
        let isRightClick = currentEvent?.type == .rightMouseUp
            || (currentEvent?.modifierFlags.contains(.control) ?? false)

        if isRightClick {
            presentContextMenu()
        } else {
            try? toggleHidden()
        }
    }

    private func presentContextMenu() {
        let menu = NSMenu()
        let toggleTitle = isHidden ? "Expand Menu Bar Items" : "Collapse Menu Bar Items"
        let toggleMenuItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleAction), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit Barveil", action: #selector(menuQuitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        guard let toggleItem else { return }
        toggleItem.menu = menu
        toggleItem.button?.performClick(nil)
        toggleItem.menu = nil
    }

    @objc
    private func menuToggleAction() {
        try? toggleHidden()
    }

    @objc
    private func menuOpenSettingsAction() {
        onOpenSettings?()
    }

    @objc
    private func menuQuitAction() {
        restoreAllOnExit()
        NSApp.terminate(nil)
    }

    // MARK: - Auto Collapse & Mouse Monitoring

    private func installMouseMonitors() {
        removeMouseMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateMouseLocation(NSEvent.mouseLocation)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.evaluateMouseLocation(NSEvent.mouseLocation)
            return event
        }
    }

    private func removeMouseMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func evaluateMouseLocation(_ mouseLocation: CGPoint) {
        let activeScreen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        let menuBarHeight = NSStatusBar.system.thickness
        let menuBarMinY: CGFloat
        if let screen = activeScreen {
            menuBarMinY = screen.frame.maxY - max(menuBarHeight, screen.frame.maxY - screen.visibleFrame.maxY)
        } else {
            menuBarMinY = 0
        }

        if stateMachine.shouldScheduleAutoCollapse(mouseLocation: mouseLocation, menuBarMinY: menuBarMinY) {
            scheduleAutoCollapseIfNeeded()
        } else {
            cancelAutoCollapseTimer()
        }
    }

    private func scheduleAutoCollapseIfNeeded() {
        guard autoCollapseTask == nil else { return }
        let delay = stateMachine.autoCollapseDelay
        autoCollapseTask = Task { @MainActor [weak self] in
            let nanoseconds = UInt64(delay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.autoCollapseTask = nil
            if !self.stateMachine.isHidden, self.stateMachine.autoCollapseEnabled {
                try? self.setHidden(true)
            }
        }
    }

    private func cancelAutoCollapseTimer() {
        autoCollapseTask?.cancel()
        autoCollapseTask = nil
    }

    // MARK: - Multi-Screen & Notch Detection

    private func installScreenObserver() {
        removeScreenObserver()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateCurrentScreenNotch()
            }
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func evaluateCurrentScreenNotch() {
        let hasNotch = NSScreen.main?.auxiliaryTopLeftArea != nil
        if stateMachine.handleScreenParametersChanged(hasNotch: hasNotch) {
            isHidden = stateMachine.isHidden
            cancelAutoCollapseTimer()
            applyVisualState()
        }
    }

    // MARK: - Global Hotkey

    private func registerGlobalHotkey() {
        hotkeyManager.register(hotkeyDescriptor) { [weak self] in
            try? self?.toggleHidden()
        }
    }
}
