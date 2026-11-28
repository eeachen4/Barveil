import AppKit
import Combine
import Foundation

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
    private let hotkeyManager = GlobalHotkeyManager()
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var autoCollapseTask: Task<Void, Never>?
    private var isStarted: Bool = false

    public init(stateMachine: LegacyHidingStateMachine = LegacyHidingStateMachine()) {
        self.stateMachine = stateMachine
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

    /// Window number of `separatorItem`, useful for window-list filtering in Milestone 4.
    /// Uses `CGWindowID(exactly:)` because macOS 26+ Control Center remote status items can assign 64-bit synthetic window numbers.
    public var separatorWindowID: CGWindowID? {
        guard let windowNumber = separatorItem?.button?.window?.windowNumber,
              windowNumber > 0,
              let exactID = CGWindowID(exactly: windowNumber) else {
            return nil
        }
        return exactID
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
        // in that case, enumerate real running apps so Settings displays meaningful app names and icons.
        let nonControlCenterScanned = scanned.filter { $0.bundleIdentifier != "com.apple.controlcenter" }
        if !nonControlCenterScanned.isEmpty {
            return scanned
        }

        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.barveil.app"
        return NSWorkspace.shared.runningApplications
            .filter { app in
                guard let bundleID = app.bundleIdentifier, bundleID != ownBundleID else { return false }
                guard app.activationPolicy == .accessory || app.activationPolicy == .regular else { return false }
                // Exclude internal Apple background daemons/agents under /System/Library/ so Settings lists real user apps.
                if let bundlePath = app.bundleURL?.path, bundlePath.hasPrefix("/System/Library/") {
                    return false
                }
                return true
            }
            .map { app in
                MenuBarItem(
                    id: app.bundleIdentifier ?? "pid:\(app.processIdentifier)",
                    bundleIdentifier: app.bundleIdentifier ?? "",
                    appName: app.localizedName ?? "Unknown",
                    section: .visible,
                    windowID: nil,
                    frame: .zero,
                    pid: app.processIdentifier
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
