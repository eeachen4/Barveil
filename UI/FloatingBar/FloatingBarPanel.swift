import AppKit
import BarveilCore
import SwiftUI

/// Borderless, non-activating frosted glass `NSPanel` anchored `6pt` below Barveil's toggle button.
/// Dismisses with a smooth fade-out when clicking outside or pressing `Esc`.
@MainActor
public final class FloatingBarPanel: NSPanel {
    public var onDismiss: (() -> Void)?

    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var anchorButtonFrame: CGRect = .zero
    private var isDismissing: Bool = false

    public init(rootView: FloatingBarView, appearance: NSAppearance? = nil) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 42),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.level = .popUpMenu
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovable = false
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        if let appearance {
            self.appearance = appearance
        }

        let visualEffect = NSVisualEffectView()
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        if let appearance {
            visualEffect.appearance = appearance
        }
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 12
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.5
        visualEffect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        visualEffect.addSubview(hostingView)

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor)
        ])

        self.contentView = visualEffect
        let fittingSize = hostingView.fittingSize
        self.setContentSize(NSSize(width: max(120, fittingSize.width), height: max(40, fittingSize.height)))
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            dismissAnimated()
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        dismissAnimated()
    }

    /// Presents the panel anchored `6pt` below `anchorFrame` with screen edge overflow clamping.
    public func present(anchoredTo anchorFrame: CGRect, on screen: NSScreen? = NSScreen.main) {
        isDismissing = false
        anchorButtonFrame = anchorFrame
        let targetScreen = screen ?? NSScreen.main
        let screenBounds = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panelRect = FloatingBarLayout.panelFrame(
            anchorFrame: anchorFrame,
            panelSize: frame.size,
            screenFrame: screenBounds
        )
        setFrame(panelRect, display: true)
        alphaValue = 0
        orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1.0
        }

        installDismissMonitors()
    }

    /// Fades out the panel, removes monitors, and triggers `onDismiss`.
    public func dismissAnimated() {
        guard !isDismissing else { return }
        isDismissing = true
        removeDismissMonitors()

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.orderOut(nil)
                self.isDismissing = false
                self.onDismiss?()
            }
        })
    }

    public func dismissImmediately() {
        removeDismissMonitors()
        orderOut(nil)
        isDismissing = false
        onDismiss?()
    }

    private func installDismissMonitors() {
        removeDismissMonitors()

        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if event.type == .keyDown {
                    if event.keyCode == 53 {
                        self.dismissAnimated()
                    }
                    return
                }
                let mouseLoc = NSEvent.mouseLocation
                if !self.frame.contains(mouseLoc), !self.anchorButtonFrame.contains(mouseLoc) {
                    self.dismissAnimated()
                }
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                self.dismissAnimated()
                return nil
            }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                let screenPoint = NSEvent.mouseLocation
                if !self.frame.contains(screenPoint), !self.anchorButtonFrame.contains(screenPoint) {
                    self.dismissAnimated()
                }
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}
