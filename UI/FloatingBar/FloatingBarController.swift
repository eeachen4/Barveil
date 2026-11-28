import AppKit
import BarveilCore
import Foundation

/// Coordinates `MenuBarWindowScanner`, `MenuBarCaptureService`, `FloatingBarPanel`, and `FloatingBarClickForwarder`
/// for `LegacyMenuBarEngine`'s Floating Bar mode.
@MainActor
public final class FloatingBarController {
    public typealias ScreenRecordingProvider = @MainActor () -> Bool
    public typealias ToggleFrameProvider = @MainActor (LegacyMenuBarEngine) -> CGRect?
    public typealias HiddenItemsScanner = @MainActor (_ separatorBoundaryX: CGFloat, _ excludedWindowIDs: Set<CGWindowID>) -> [MenuBarItem]
    public typealias RawWindowsProvider = @MainActor () -> [RawStatusWindowInfo]
    public typealias CaptureBatchPerformer = @MainActor (_ items: [MenuBarItem], _ backingScaleFactor: CGFloat) async -> FloatingBarCaptureBatch
    public typealias PanelPresenter = @MainActor (
        _ view: FloatingBarView,
        _ toggleFrame: CGRect,
        _ screen: NSScreen?,
        _ appearance: NSAppearance?
    ) -> Void

    private let scanner: MenuBarWindowScanner
    private let captureService: MenuBarCaptureService
    private let clickForwarder: FloatingBarClickForwarder
    private let screenRecordingGrantedProvider: ScreenRecordingProvider
    private let toggleFrameProvider: ToggleFrameProvider
    private let hiddenItemsScanner: HiddenItemsScanner
    private let rawWindowsProvider: RawWindowsProvider
    private let captureBatchPerformer: CaptureBatchPerformer
    private let panelPresenter: PanelPresenter?
    private let expandSettleStepNanoseconds: UInt64

    private var panel: FloatingBarPanel?
    private var lastDismissDate: Date = .distantPast
    nonisolated(unsafe) private var showTask: Task<Void, Never>?
    private var showGeneration: UInt64 = 0

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public var isShowingInFlight: Bool {
        showTask != nil
    }

    public init(
        scanner: MenuBarWindowScanner = MenuBarWindowScanner(),
        captureService: MenuBarCaptureService? = nil,
        clickForwarder: FloatingBarClickForwarder? = nil,
        screenRecordingGrantedProvider: ScreenRecordingProvider? = nil,
        toggleFrameProvider: ToggleFrameProvider? = nil,
        hiddenItemsScanner: HiddenItemsScanner? = nil,
        rawWindowsProvider: RawWindowsProvider? = nil,
        captureBatchPerformer: CaptureBatchPerformer? = nil,
        panelPresenter: PanelPresenter? = nil,
        expandSettleStepNanoseconds: UInt64 = 25_000_000
    ) {
        let resolvedCaptureService = captureService ?? MenuBarCaptureService()
        self.scanner = scanner
        self.captureService = resolvedCaptureService
        self.clickForwarder = clickForwarder ?? FloatingBarClickForwarder()
        self.screenRecordingGrantedProvider = screenRecordingGrantedProvider ?? {
            PermissionManager.shared.checkScreenRecording().isGranted
        }
        self.toggleFrameProvider = toggleFrameProvider ?? { engine in
            engine.toggleButtonScreenFrame
        }
        self.hiddenItemsScanner = hiddenItemsScanner ?? { boundaryX, excluded in
            scanner.scanHiddenItems(separatorMinX: boundaryX, excludedWindowIDs: excluded)
        }
        self.rawWindowsProvider = rawWindowsProvider ?? {
            scanner.snapshotRawWindows()
        }
        self.captureBatchPerformer = captureBatchPerformer ?? { items, scale in
            await resolvedCaptureService.captureOnce(items: items, backingScaleFactor: scale)
        }
        self.panelPresenter = panelPresenter
        self.expandSettleStepNanoseconds = expandSettleStepNanoseconds
    }

    deinit {
        showTask?.cancel()
    }

    public func toggle(
        for engine: LegacyMenuBarEngine,
        onOpenSettings: @escaping () -> Void
    ) {
        // Rapid second toggle while a show/capture cycle is still in-flight cancels it cleanly.
        if let pending = showTask {
            pending.cancel()
            showTask = nil
            return
        }

        if let panel, panel.isVisible {
            panel.dismissAnimated()
            return
        }

        // Prevent immediate reopen when toggle button click also triggered click-outside dismissal.
        if Date().timeIntervalSince(lastDismissDate) < 0.25 {
            return
        }

        showGeneration &+= 1
        let generation = showGeneration
        showTask = Task { @MainActor [weak self, weak engine] in
            defer {
                if let self, self.showGeneration == generation {
                    self.showTask = nil
                }
            }
            guard let self, let engine, !Task.isCancelled else { return }
            await self.show(for: engine, onOpenSettings: onOpenSettings)
        }
    }

    public func dismiss() {
        showTask?.cancel()
        showTask = nil
        panel?.dismissImmediately()
    }

    /// Awaits completion of any currently active `showTask` (useful in deterministic tests).
    internal func waitForPendingShow() async {
        await showTask?.value
    }

    private func show(
        for engine: LegacyMenuBarEngine,
        onOpenSettings: @escaping () -> Void
    ) async {
        guard !Task.isCancelled else { return }
        guard let toggleFrame = toggleFrameProvider(engine) else { return }

        // Use separator's right edge (`maxX`) when collapsed (10_000 pt width extends left)
        // and `minX` when expanded so hidden items strictly to the left of the divider are always matched.
        let separatorBoundaryX: CGFloat
        if let sepFrame = engine.separatorScreenFrame {
            separatorBoundaryX = engine.isHidden ? sepFrame.maxX : sepFrame.minX
        } else {
            separatorBoundaryX = toggleFrame.minX
        }
        var excluded: Set<CGWindowID> = []
        if let sepID = engine.separatorWindowID {
            excluded.insert(sepID)
        }

        let screen = NSScreen.screens.first(where: { $0.frame.contains(toggleFrame.origin) }) ?? NSScreen.main
        let wasHidden = engine.isHidden
        let hiddenItems = hiddenItemsScanner(separatorBoundaryX, excluded)

        // On macOS 14-26, ScreenCaptureKit returns SCStreamError -3811 for windows pushed completely off-display
        // (e.g. x < 0 when separator length is 10_000). When Screen Recording is granted and hidden icons are off-display,
        // briefly restore separator width for one-shot capture (~60ms) and guarantee rollback via `defer`.
        let needsTemporaryOnDisplayCapture = wasHidden
            && screenRecordingGrantedProvider()
            && hiddenItems.contains(where: { $0.frame.maxX <= 0 })

        let batch: FloatingBarCaptureBatch
        if needsTemporaryOnDisplayCapture {
            let targetWindowIDs = Set(hiddenItems.compactMap(\.windowID))
            var didTemporarilyExpand = false
            defer {
                if didTemporarilyExpand {
                    try? engine.setHidden(true)
                }
            }

            try? engine.setHidden(false)
            didTemporarilyExpand = true

            // Wait briefly (up to ~250ms) for WindowServer to move separator & hidden items back onto the display.
            do {
                for _ in 0..<10 {
                    try await Task.sleep(nanoseconds: expandSettleStepNanoseconds)
                    guard !Task.isCancelled else { return }
                    if let sepMinX = engine.separatorScreenFrame?.minX, sepMinX >= 0 {
                        break
                    }
                }
            } catch {
                // CancellationError or sleep interruption: `defer` immediately restores hidden state.
                return
            }

            guard !Task.isCancelled else { return }

            let refreshedRaw = rawWindowsProvider()
            let refreshedByID = Dictionary(uniqueKeysWithValues: refreshedRaw.map { ($0.windowID, $0) })
            let updatedHiddenItems: [MenuBarItem] = hiddenItems.map { item in
                guard let wid = item.windowID, let live = refreshedByID[wid] else { return item }
                return MenuBarItem(
                    id: item.id,
                    bundleIdentifier: item.bundleIdentifier,
                    appName: item.appName,
                    section: .hidden,
                    windowID: wid,
                    frame: live.bounds,
                    pid: item.pid,
                    title: item.title
                )
            }.filter { item in
                guard let wid = item.windowID else { return true }
                return targetWindowIDs.contains(wid)
            }

            batch = await captureBatchPerformer(
                updatedHiddenItems,
                screen?.backingScaleFactor ?? 2.0
            )
            guard !Task.isCancelled else { return }

            try? engine.setHidden(true)
            didTemporarilyExpand = false
        } else {
            batch = await captureBatchPerformer(
                hiddenItems,
                screen?.backingScaleFactor ?? 2.0
            )
            guard !Task.isCancelled else { return }
        }

        let view = FloatingBarView(
            items: batch.items,
            needsScreenRecordingPermission: batch.needsScreenRecordingPermission,
            onItemClick: { [weak self, weak engine] item, button in
                guard let self else { return }
                self.panel?.dismissImmediately()
                Task { @MainActor [weak self, weak engine] in
                    guard let self else { return }
                    _ = await self.clickForwarder.forwardClick(
                        on: item,
                        button: button,
                        temporarilyExpand: { [weak engine] in
                            try? engine?.setHidden(false)
                        },
                        resolveUpdatedFrame: { [weak self] in
                            guard let self else { return item.frame }
                            let refreshed = self.rawWindowsProvider()
                            return refreshed.first(where: { $0.windowID == item.windowID })?.bounds ?? item.frame
                        },
                        collapseAfterMenuClosed: { [weak engine] in
                            try? engine?.setHidden(true)
                        }
                    )
                }
            },
            onRequestScreenRecording: { [weak self] in
                self?.panel?.dismissAnimated()
                _ = PermissionManager.shared.requestScreenRecording()
                PermissionManager.shared.openSystemSettings(for: .screenRecording)
            },
            onOpenSettings: { [weak self] in
                self?.panel?.dismissAnimated()
                onOpenSettings()
            }
        )

        guard !Task.isCancelled else { return }

        if let panelPresenter {
            panelPresenter(view, toggleFrame, screen, engine.menuBarAppearance)
            return
        }

        let newPanel = FloatingBarPanel(rootView: view, appearance: engine.menuBarAppearance)
        newPanel.onDismiss = { [weak self] in
            self?.lastDismissDate = Date()
            self?.captureService.clearCache()
            self?.panel = nil
        }
        self.panel = newPanel
        newPanel.present(anchoredTo: toggleFrame, on: screen)
    }
}
