import AppKit
import BarveilCore
import SwiftUI

/// Helper overlay capturing both left-click and right-click gestures cleanly on macOS 14+.
private struct MouseClickCatcherView: NSViewRepresentable {
    let onLeftClick: () -> Void
    let onRightClick: () -> Void

    func makeNSView(context: Context) -> ClickTrackingNSView {
        let view = ClickTrackingNSView()
        view.onLeftClick = onLeftClick
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: ClickTrackingNSView, context: Context) {
        nsView.onLeftClick = onLeftClick
        nsView.onRightClick = onRightClick
    }

    final class ClickTrackingNSView: NSView {
        var onLeftClick: (() -> Void)?
        var onRightClick: (() -> Void)?

        // Non-activating panel: without this the first click only makes the panel key and is swallowed.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) {
                onRightClick?()
            } else {
                onLeftClick?()
            }
        }

        override func rightMouseDown(with event: NSEvent) {
            onRightClick?()
        }
    }
}

/// Ice Bar-style frosted floating bar previewing hidden menu bar icons on macOS 14-26.
public struct FloatingBarView: View {
    public let items: [CapturedMenuBarItem]
    public let needsScreenRecordingPermission: Bool
    public let onItemClick: (MenuBarItem, FloatingBarMouseButton) -> Void
    public let onRequestScreenRecording: () -> Void
    public let onOpenSettings: () -> Void

    @State private var hoveredItemID: String?

    public init(
        items: [CapturedMenuBarItem],
        needsScreenRecordingPermission: Bool,
        onItemClick: @escaping (MenuBarItem, FloatingBarMouseButton) -> Void,
        onRequestScreenRecording: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.items = items
        self.needsScreenRecordingPermission = needsScreenRecordingPermission
        self.onItemClick = onItemClick
        self.onRequestScreenRecording = onRequestScreenRecording
        self.onOpenSettings = onOpenSettings
    }

    public var body: some View {
        HStack(spacing: 6) {
            if items.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "menubar.rectangle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Text("No hidden icons")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
            } else {
                ForEach(items) { entry in
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(hoveredItemID == entry.id ? Color.primary.opacity(0.14) : Color.clear)

                        Image(nsImage: entry.displayImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(minWidth: 22, maxWidth: 48, minHeight: 22, maxHeight: 22)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)

                        MouseClickCatcherView(
                            onLeftClick: { onItemClick(entry.item, .left) },
                            onRightClick: { onItemClick(entry.item, .right) }
                        )
                    }
                    .frame(minWidth: 36, minHeight: 34)
                    .contentShape(Rectangle())
                    .help(entry.item.appName)
                    .onHover { isHovering in
                        hoveredItemID = isHovering ? entry.id : (hoveredItemID == entry.id ? nil : hoveredItemID)
                    }
                }
            }

            if needsScreenRecordingPermission {
                Divider()
                    .frame(height: 16)
                    .padding(.horizontal, 2)

                Button(action: onRequestScreenRecording) {
                    Label("Live Preview", systemImage: "camera.viewfinder")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help("Grant optional Screen Recording permission for live menu bar thumbnails")
            }

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 2)

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Open Barveil Settings")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .fixedSize()
    }
}
