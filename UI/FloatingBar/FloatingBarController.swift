import AppKit
import BarveilCore
import Foundation

/// Coordinates `MenuBarWindowScanner`, `MenuBarCaptureService`, `FloatingBarPanel`, and `FloatingBarClickForwarder`
/// for `LegacyMenuBarEngine`'s Floating Bar mode.
@MainActor
public final class FloatingBarController {
    private let scanner = MenuBarWindowScanner()
    private let captureService = MenuBarCaptureService()
    private let clickForwarder = FloatingBarClickForwarder()
    private var panel: FloatingBarPanel?
    private var lastDismissDate: Date = .distantPast

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public init() {}

    public func toggle(
        for engine: LegacyMenuBarEngine,
        onOpenSettings: @escaping () -> Void
    ) {
        if let panel, panel.isVisible {
            panel.dismissAnimated()
            return
        }

        // Prevent immediate reopen when toggle button click also triggered click-outside dismissal.
        if Date().timeIntervalSince(lastDismissDate) < 0.25 {
            return
        }

        Task { @MainActor [weak self] in
            await self?.show(for: engine, onOpenSettings: onOpenSettings)
        }
    }

    public func dismiss() {
        panel?.dismissImmediately()
    }

    private func show(
        for engine: LegacyMenuBarEngine,
        onOpenSettings: @escaping () -> Void
    ) async {
        guard let toggleFrame = engine.toggleButtonScreenFrame else { return }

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
        let hiddenItems = scanner.scanHiddenItems(
            separatorMinX: separatorBoundaryX,
            excludedWindowIDs: excluded
        )

        // On macOS 14-26, ScreenCaptureKit returns SCStreamError -3811 for windows pushed completely off-display
        // (e.g. x < 0 when separator length is 10_000). When Screen Recording is granted and hidden icons are off-display,
        // briefly restore separator width for one-shot capture (~60ms) and immediately re-collapse before presenting.
        let needsTemporaryOnDisplayCapture = wasHidden
            && PermissionManager.shared.checkScreenRecording().isGranted
            && hiddenItems.contains(where: { $0.frame.maxX <= 0 })

        let batch: FloatingBarCaptureBatch
        if needsTemporaryOnDisplayCapture {
            let targetWindowIDs = Set(hiddenItems.compactMap(\.windowID))
            try? engine.setHidden(false)

            // Wait briefly (up to ~250ms) for WindowServer to move separator & hidden items back onto the display.
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 25_000_000)
                if let sepMinX = engine.separatorScreenFrame?.minX, sepMinX >= 0 {
                    break
                }
            }

            let refreshedRaw = scanner.snapshotRawWindows()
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

            batch = await captureService.captureOnce(
                items: updatedHiddenItems,
                backingScaleFactor: screen?.backingScaleFactor ?? 2.0
            )
            try? engine.setHidden(true)
        } else {
            batch = await captureService.captureOnce(
                items: hiddenItems,
                backingScaleFactor: screen?.backingScaleFactor ?? 2.0
            )
        }

        let view = FloatingBarView(
            items: batch.items,
            needsScreenRecordingPermission: batch.needsScreenRecordingPermission,
            onItemClick: { [weak self, weak engine] item, button in
                guard let self, let engine else { return }
                self.panel?.dismissImmediately()
                Task { @MainActor [weak self, weak engine] in
                    guard let self, let engine else { return }
                    _ = await self.clickForwarder.forwardClick(
                        on: item,
                        button: button,
                        temporarilyExpand: {
                            try? engine.setHidden(false)
                        },
                        resolveUpdatedFrame: { [weak self] in
                            guard let self else { return item.frame }
                            let refreshed = self.scanner.snapshotRawWindows()
                            return refreshed.first(where: { $0.windowID == item.windowID })?.bounds ?? item.frame
                        },
                        collapseAfterMenuClosed: {
                            try? engine.setHidden(true)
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
