import AppKit
import CoreGraphics
import Foundation

/// Pure state machine governing `LegacyMenuBarEngine` collapse/expand transitions,
/// auto-collapse eligibility, external non-notch display auto-expand, and exit restoration.
public struct LegacyHidingStateMachine: Equatable, Sendable {
    public static let collapsedSeparatorLength: CGFloat = 10_000
    public static let expandedSeparatorLength: CGFloat = NSStatusItem.variableLength

    public private(set) var isHidden: Bool
    public var autoCollapseEnabled: Bool
    public var autoCollapseDelay: TimeInterval
    public var autoExpandOnExternalDisplay: Bool
    public private(set) var isSuspendedForExternalDisplay: Bool
    private var hiddenStateBeforeExternalDisplay: Bool?

    public init(
        isHidden: Bool = false,
        autoCollapseEnabled: Bool = true,
        autoCollapseDelay: TimeInterval = 5.0,
        autoExpandOnExternalDisplay: Bool = true
    ) {
        self.isHidden = isHidden
        self.autoCollapseEnabled = autoCollapseEnabled
        self.autoCollapseDelay = max(0.5, autoCollapseDelay)
        self.autoExpandOnExternalDisplay = autoExpandOnExternalDisplay
        self.isSuspendedForExternalDisplay = false
        self.hiddenStateBeforeExternalDisplay = nil
    }

    /// Target width of `separatorItem` in the menu bar.
    public var separatorLength: CGFloat {
        isHidden ? Self.collapsedSeparatorLength : Self.expandedSeparatorLength
    }

    /// SF Symbol shown on `toggleItem`.
    public var toggleSymbolName: String {
        isHidden ? "chevron.left" : "chevron.right"
    }

    public mutating func setHidden(_ hidden: Bool) {
        isHidden = hidden
        if hidden {
            isSuspendedForExternalDisplay = false
            hiddenStateBeforeExternalDisplay = nil
        }
    }

    @discardableResult
    public mutating func toggle() -> Bool {
        setHidden(!isHidden)
        return isHidden
    }

    /// Adapts hidden state when displays change.
    /// - Parameter hasNotch: Whether the active main screen has a notch (`NSScreen.main?.auxiliaryTopLeftArea != nil`).
    /// - Returns: `true` if `isHidden` changed.
    @discardableResult
    public mutating func handleScreenParametersChanged(hasNotch: Bool) -> Bool {
        guard autoExpandOnExternalDisplay else {
            isSuspendedForExternalDisplay = false
            hiddenStateBeforeExternalDisplay = nil
            return false
        }

        if !hasNotch {
            // External non-notch display: automatically expand so full bar space is used.
            guard isHidden else {
                isSuspendedForExternalDisplay = true
                hiddenStateBeforeExternalDisplay = false
                return false
            }
            hiddenStateBeforeExternalDisplay = true
            isSuspendedForExternalDisplay = true
            isHidden = false
            return true
        } else {
            // Returned to a notched display: restore prior hidden state if it was auto-expanded.
            guard isSuspendedForExternalDisplay else {
                return false
            }
            let shouldRestoreHidden = hiddenStateBeforeExternalDisplay ?? false
            isSuspendedForExternalDisplay = false
            hiddenStateBeforeExternalDisplay = nil
            if isHidden != shouldRestoreHidden {
                isHidden = shouldRestoreHidden
                return true
            }
            return false
        }
    }

    /// Determines whether an auto-collapse timer should be armed for a given cursor position in AppKit screen coordinates.
    public func shouldScheduleAutoCollapse(mouseLocation: CGPoint, menuBarMinY: CGFloat) -> Bool {
        guard !isHidden, autoCollapseEnabled, !isSuspendedForExternalDisplay else {
            return false
        }
        return mouseLocation.y < menuBarMinY
    }

    /// Forces full restoration on app exit or termination signal.
    public mutating func restoreAllOnExit() {
        isHidden = false
        isSuspendedForExternalDisplay = false
        hiddenStateBeforeExternalDisplay = nil
    }
}
