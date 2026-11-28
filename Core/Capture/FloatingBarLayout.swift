import CoreGraphics
import Foundation

/// Pure layout calculator for positioning the Floating Bar panel directly below the Barveil toggle button
/// while clamping horizontally and vertically inside the visible screen bounds.
public enum FloatingBarLayout {
    public static let defaultAnchorSpacing: CGFloat = 6
    public static let defaultEdgeInset: CGFloat = 8

    /// Computes the AppKit-coordinate frame for the Floating Bar panel.
    /// - Parameters:
    ///   - anchorFrame: Frame of the status bar toggle button in AppKit screen coordinates (bottom-left origin).
    ///   - panelSize: Desired width and height of the floating bar panel.
    ///   - screenFrame: Visible or full bounds of the target screen in AppKit coordinates.
    ///   - spacing: Vertical gap below the toggle button (defaults to `6pt`).
    ///   - edgeInset: Minimum padding from left/right/bottom screen edges (defaults to `8pt`).
    public static func panelFrame(
        anchorFrame: CGRect,
        panelSize: CGSize,
        screenFrame: CGRect,
        spacing: CGFloat = defaultAnchorSpacing,
        edgeInset: CGFloat = defaultEdgeInset
    ) -> CGRect {
        let clampedWidth = min(panelSize.width, max(0, screenFrame.width - edgeInset * 2))
        let clampedHeight = min(panelSize.height, max(0, screenFrame.height - edgeInset * 2))

        let idealX = anchorFrame.midX - clampedWidth / 2
        let minAllowedX = screenFrame.minX + edgeInset
        let maxAllowedX = max(minAllowedX, screenFrame.maxX - edgeInset - clampedWidth)
        let finalX = min(max(idealX, minAllowedX), maxAllowedX)

        let idealY = anchorFrame.minY - spacing - clampedHeight
        let minAllowedY = screenFrame.minY + edgeInset
        let finalY = max(idealY, minAllowedY)

        return CGRect(x: round(finalX), y: round(finalY), width: clampedWidth, height: clampedHeight)
    }
}
