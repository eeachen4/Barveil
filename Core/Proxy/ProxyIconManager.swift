import AppKit
import Combine
import Foundation

/// Abstraction over `NSStatusItem` so `ProxyIconManager` lifecycle can be tested deterministically.
@MainActor
public protocol ProxyStatusItemHandle: AnyObject {
    var image: NSImage? { get set }
    var toolTip: String? { get set }
    func presentContextMenu(_ menu: NSMenu)
    func remove()
}

/// Live `NSStatusItem`-backed implementation of `ProxyStatusItemHandle`.
@MainActor
public final class SystemProxyStatusItemHandle: NSObject, ProxyStatusItemHandle {
    private let statusItem: NSStatusItem
    private let onLeftClick: () -> Void
    private let onRightClick: () -> Void

    public init(
        autosaveName: String,
        onLeftClick: @escaping () -> Void,
        onRightClick: @escaping () -> Void
    ) {
        // Place newly mounted proxy icons visibly to the right of Barveil's divider by default.
        UserDefaults.standard.register(defaults: [
            "NSStatusItem Preferred Position \(autosaveName)": 180.0
        ])
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.onLeftClick = onLeftClick
        self.onRightClick = onRightClick
        super.init()

        statusItem.autosaveName = autosaveName
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    public var image: NSImage? {
        get { statusItem.button?.image }
        set { statusItem.button?.image = newValue }
    }

    public var toolTip: String? {
        get { statusItem.button?.toolTip }
        set { statusItem.button?.toolTip = newValue }
    }

    public func presentContextMenu(_ menu: NSMenu) {
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    public func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    @objc
    private func handleButtonClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)
        if isRightClick {
            onRightClick()
        } else {
            onLeftClick()
        }
    }
}

/// Dynamically manages custom proxy `NSStatusItem` instances for third-party applications.
/// Automatically mounts proxy icons when target apps launch and tears them down when target apps terminate.
@MainActor
public final class ProxyIconManager: NSObject, ObservableObject {
    public nonisolated static let iconPointSize = CGSize(width: 18, height: 18)

    public typealias StatusItemFactory = @MainActor (
        _ config: ProxyIconConfig,
        _ onLeftClick: @escaping () -> Void,
        _ onRightClick: @escaping () -> Void
    ) -> any ProxyStatusItemHandle

    public typealias RunningAppsProvider = @MainActor () -> Set<String>

    @Published public private(set) var configs: [ProxyIconConfig] = []
    @Published public private(set) var mountedConfigIDs: Set<UUID> = []

    public var onRequestChangeIcon: ((ProxyIconConfig) -> Void)?
    public var onRestoreOriginalIcon: ((ProxyIconConfig) -> Void)?
    public var onOpenSettings: (() -> Void)?

    public let eventForwarder: EventForwarder
    private let statusItemFactory: StatusItemFactory
    private let runningAppsProvider: RunningAppsProvider
    private var handlesByConfigID: [UUID: any ProxyStatusItemHandle] = [:]
    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var isStarted: Bool = false

    public init(
        eventForwarder: EventForwarder? = nil,
        statusItemFactory: StatusItemFactory? = nil,
        runningAppsProvider: RunningAppsProvider? = nil
    ) {
        self.eventForwarder = eventForwarder ?? EventForwarder()
        self.statusItemFactory = statusItemFactory ?? { config, onLeftClick, onRightClick in
            SystemProxyStatusItemHandle(
                autosaveName: "com.barveil.proxy.\(config.id.uuidString)",
                onLeftClick: onLeftClick,
                onRightClick: onRightClick
            )
        }
        self.runningAppsProvider = runningAppsProvider ?? {
            Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        }
        super.init()
    }

    public func start(with initialConfigs: [ProxyIconConfig]) {
        configs = initialConfigs
        if !isStarted {
            isStarted = true
            installWorkspaceObservers()
        }
        syncWithRunningApplications()
    }

    public func stop() {
        removeWorkspaceObservers()
        removeAllMountedItems()
        isStarted = false
    }

    public func updateConfigs(_ newConfigs: [ProxyIconConfig]) {
        configs = newConfigs
        syncWithRunningApplications()
    }

    public func upsertConfig(_ config: ProxyIconConfig) {
        if let idx = configs.firstIndex(where: { $0.id == config.id }) {
            configs[idx] = config
        } else {
            configs.append(config)
        }
        syncWithRunningApplications()
    }

    public func removeConfig(id: UUID) {
        configs.removeAll { $0.id == id }
        unmount(configID: id)
    }

    /// Synchronizes mounted proxy status items with currently running applications.
    public func syncWithRunningApplications() {
        let runningBundleIDs = runningAppsProvider()
        let activeConfigIDs = Set(configs.map(\.id))

        // Unmount handles for deleted configs.
        for existingID in Array(handlesByConfigID.keys) where !activeConfigIDs.contains(existingID) {
            unmount(configID: existingID)
        }

        for config in configs {
            let shouldBeMounted = config.isEnabled && runningBundleIDs.contains(config.targetBundleID)
            if shouldBeMounted {
                mountOrUpdate(config)
            } else {
                unmount(configID: config.id)
            }
        }
    }

    /// Invoked when `NSWorkspace.didLaunchApplicationNotification` fires (or directly in tests).
    public func handleApplicationLaunched(bundleIdentifier: String) {
        for config in configs where config.isEnabled && config.targetBundleID == bundleIdentifier {
            mountOrUpdate(config)
        }
    }

    /// Invoked when `NSWorkspace.didTerminateApplicationNotification` fires (or directly in tests).
    public func handleApplicationTerminated(bundleIdentifier: String) {
        for config in configs where config.targetBundleID == bundleIdentifier {
            unmount(configID: config.id)
        }
    }

    public func removeAllMountedItems() {
        for id in Array(handlesByConfigID.keys) {
            unmount(configID: id)
        }
    }

    // MARK: - Icon Rendering & Import (18x18 pt, SVG/PNG, Template Mode)

    /// Scales and center-crops an SF Symbol or imported SVG/PNG image to `18x18 pt`
    /// and configures `isTemplate` for light/dark menu bar adaptation.
    public static func renderIcon(
        for config: ProxyIconConfig,
        targetSize: CGSize = ProxyIconManager.iconPointSize
    ) -> NSImage? {
        let sourceImage: NSImage?
        switch config.customIconType {
        case .sfSymbol(let symbolName):
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: min(targetSize.width, targetSize.height) * 0.78, weight: .medium)
            sourceImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: config.targetAppName ?? config.targetBundleID)?
                .withSymbolConfiguration(symbolConfig)
        case .customImage(let filePath):
            sourceImage = NSImage(contentsOfFile: filePath)
        }

        guard let sourceImage else { return nil }
        return normalizedIconImage(from: sourceImage, targetSize: targetSize, isTemplate: config.isTemplate)
    }

    /// Draws `source` scaled with aspect-fill center crop (or aspect-fit for symbols) into an exact `18x18 pt` `NSImage`.
    public static func normalizedIconImage(
        from source: NSImage,
        targetSize: CGSize = ProxyIconManager.iconPointSize,
        isTemplate: Bool
    ) -> NSImage {
        let rendered = NSImage(size: targetSize, flipped: false) { dstRect in
            let srcSize = source.size
            guard srcSize.width > 0, srcSize.height > 0 else {
                source.draw(in: dstRect)
                return true
            }

            let aspectRatio = srcSize.width / srcSize.height
            let targetRatio = dstRect.width / dstRect.height

            let drawRect: NSRect
            if aspectRatio > targetRatio {
                // Wider than target -> fit height, center-crop horizontally
                let scaledWidth = dstRect.height * aspectRatio
                let xOffset = (dstRect.width - scaledWidth) / 2
                drawRect = NSRect(x: xOffset, y: 0, width: scaledWidth, height: dstRect.height)
            } else {
                // Taller than target -> fit width, center-crop vertically
                let scaledHeight = dstRect.width / aspectRatio
                let yOffset = (dstRect.height - scaledHeight) / 2
                drawRect = NSRect(x: 0, y: yOffset, width: dstRect.width, height: scaledHeight)
            }

            NSGraphicsContext.current?.imageInterpolation = .high
            source.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        rendered.size = targetSize
        rendered.isTemplate = isTemplate
        return rendered
    }

    /// Copies a user-selected PNG/SVG image into `~/Library/Application Support/Barveil/Icons/` for stable persistence.
    public static func importCustomIconFile(
        from sourceURL: URL,
        storageDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let baseDir: URL
        if let storageDirectory {
            baseDir = storageDirectory
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            baseDir = appSupport
                .appendingPathComponent("Barveil", isDirectory: true)
                .appendingPathComponent("Icons", isDirectory: true)
        }

        if !fileManager.fileExists(atPath: baseDir.path) {
            try fileManager.createDirectory(at: baseDir, withIntermediateDirectories: true)
        }

        let ext = sourceURL.pathExtension.isEmpty ? "png" : sourceURL.pathExtension.lowercased()
        let destURL = baseDir.appendingPathComponent("\(UUID().uuidString).\(ext)")
        try fileManager.copyItem(at: sourceURL, to: destURL)
        return destURL
    }

    // MARK: - Private Mounting & Observers

    private func mountOrUpdate(_ config: ProxyIconConfig) {
        let renderedImage = Self.renderIcon(for: config)
            ?? NSImage(systemSymbolName: "app.fill", accessibilityDescription: config.targetBundleID)
        renderedImage?.isTemplate = config.isTemplate

        if let existing = handlesByConfigID[config.id] {
            existing.image = renderedImage
            existing.toolTip = config.targetAppName ?? config.targetBundleID
            return
        }

        let configID = config.id
        let handle = statusItemFactory(
            config,
            { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, let liveConfig = self.configs.first(where: { $0.id == configID }) else { return }
                    _ = await self.eventForwarder.handleLeftClick(for: liveConfig)
                }
            },
            { [weak self] in
                guard let self,
                      let liveConfig = self.configs.first(where: { $0.id == configID }),
                      let liveHandle = self.handlesByConfigID[configID] else { return }
                let menu = self.eventForwarder.makeContextMenu(
                    for: liveConfig,
                    target: self,
                    changeIconAction: #selector(self.menuChangeIcon(_:)),
                    restoreOriginalAction: #selector(self.menuRestoreOriginal(_:)),
                    openSettingsAction: #selector(self.menuOpenSettings(_:))
                )
                liveHandle.presentContextMenu(menu)
            }
        )
        handle.image = renderedImage
        handle.toolTip = config.targetAppName ?? config.targetBundleID
        handlesByConfigID[config.id] = handle
        mountedConfigIDs.insert(config.id)
    }

    private func unmount(configID: UUID) {
        if let handle = handlesByConfigID.removeValue(forKey: configID) {
            handle.remove()
        }
        mountedConfigIDs.remove(configID)
    }

    private func installWorkspaceObservers() {
        removeWorkspaceObservers()
        let wsCenter = NSWorkspace.shared.notificationCenter

        launchObserver = wsCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            Task { @MainActor [weak self] in
                self?.handleApplicationLaunched(bundleIdentifier: bundleID)
            }
        }

        terminateObserver = wsCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else { return }
            Task { @MainActor [weak self] in
                self?.handleApplicationTerminated(bundleIdentifier: bundleID)
            }
        }
    }

    private func removeWorkspaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        if let launchObserver {
            wsCenter.removeObserver(launchObserver)
            self.launchObserver = nil
        }
        if let terminateObserver {
            wsCenter.removeObserver(terminateObserver)
            self.terminateObserver = nil
        }
    }

    @objc
    private func menuChangeIcon(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let config = configs.first(where: { $0.id == id }) else { return }
        onRequestChangeIcon?(config)
    }

    @objc
    private func menuRestoreOriginal(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let config = configs.first(where: { $0.id == id }) else { return }
        removeConfig(id: id)
        onRestoreOriginalIcon?(config)
    }

    @objc
    private func menuOpenSettings(_ sender: Any?) {
        onOpenSettings?()
    }
}
