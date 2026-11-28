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

        let hiddenItems = scanner.scanHiddenItems(
            separatorMinX: separatorBoundaryX,
            excludedWindowIDs: excluded
        )

        let screen = NSScreen.screens.first(where: { $0.frame.contains(toggleFrame.origin) }) ?? NSScreen.main
        let batch = await captureService.captureOnce(
            items: hiddenItems,
            backingScaleFactor: screen?.backingScaleFactor ?? 2.0
        )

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

        let newPanel = FloatingBarPanel(rootView: view)
        newPanel.onDismiss = { [weak self] in
            self?.lastDismissDate = Date()
            self?.captureService.clearCache()
            self?.panel = nil
        }
        self.panel = newPanel
        newPanel.present(anchoredTo: toggleFrame, on: screen)
    }
}
