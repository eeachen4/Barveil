import AppKit
import CoreGraphics
import Foundation
import os
import XCTest
@testable import BarveilCore
@testable import BarveilUI

final class Milestone4Tests: XCTestCase {
    func testWindowScannerFiltersStatusLevelExcludesOwnPIDAndSelectsLeftOfSeparator() {
        let ownPID: pid_t = 999
        let separatorX: CGFloat = 1100
        let statusLayer = MenuBarWindowScanner.statusWindowLevel

        let windows: [RawStatusWindowInfo] = [
            // Valid hidden icon (left of separator)
            RawStatusWindowInfo(
                windowID: 101,
                ownerPID: 201,
                ownerName: "Raycast",
                layer: statusLayer,
                bounds: CGRect(x: 920, y: 0, width: 28, height: 24),
                alpha: 1.0,
                bundleIdentifier: "com.raycast.macos"
            ),
            // Valid hidden icon further left (should sort before Raycast)
            RawStatusWindowInfo(
                windowID: 102,
                ownerPID: 202,
                ownerName: "Dropbox",
                layer: statusLayer,
                bounds: CGRect(x: 860, y: 0, width: 24, height: 24),
                alpha: 1.0,
                bundleIdentifier: "com.getdropbox.dropbox"
            ),
            // Visible icon (right of separator) -> must be excluded from hidden items
            RawStatusWindowInfo(
                windowID: 103,
                ownerPID: 203,
                ownerName: "ControlCenter",
                layer: statusLayer,
                bounds: CGRect(x: 1180, y: 0, width: 28, height: 24),
                alpha: 1.0,
                bundleIdentifier: "com.apple.controlcenter"
            ),
            // Own Barveil window -> must be excluded
            RawStatusWindowInfo(
                windowID: 104,
                ownerPID: ownPID,
                ownerName: "Barveil",
                layer: statusLayer,
                bounds: CGRect(x: 900, y: 0, width: 24, height: 24),
                alpha: 1.0,
                bundleIdentifier: "com.barveil.app"
            ),
            // Non-status layer window -> must be excluded
            RawStatusWindowInfo(
                windowID: 105,
                ownerPID: 205,
                ownerName: "Finder",
                layer: 0,
                bounds: CGRect(x: 800, y: 0, width: 30, height: 24),
                alpha: 1.0,
                bundleIdentifier: "com.apple.finder"
            ),
            // Zero-width invalid window -> must be excluded
            RawStatusWindowInfo(
                windowID: 106,
                ownerPID: 206,
                ownerName: "GhostApp",
                layer: statusLayer,
                bounds: CGRect(x: 840, y: 0, width: 0, height: 24),
                alpha: 1.0,
                bundleIdentifier: "com.example.ghost"
            ),
            // Transparent window -> must be excluded
            RawStatusWindowInfo(
                windowID: 107,
                ownerPID: 207,
                ownerName: "InvisibleApp",
                layer: statusLayer,
                bounds: CGRect(x: 830, y: 0, width: 24, height: 24),
                alpha: 0.0,
                bundleIdentifier: "com.example.invisible"
            ),
            // Explicitly excluded separator window ID -> must be excluded
            RawStatusWindowInfo(
                windowID: 108,
                ownerPID: 208,
                ownerName: "ExcludedWindow",
                layer: statusLayer,
                bounds: CGRect(x: 820, y: 0, width: 24, height: 24),
                alpha: 1.0,
                bundleIdentifier: "com.example.excluded"
            )
        ]

        let hiddenItems = MenuBarWindowScanner.filterHiddenItems(
            from: windows,
            separatorMinX: separatorX,
            ownPID: ownPID,
            excludedWindowIDs: [108]
        )

        XCTAssertEqual(hiddenItems.count, 2)
        XCTAssertEqual(hiddenItems[0].appName, "Dropbox")
        XCTAssertEqual(hiddenItems[0].section, .hidden)
        XCTAssertEqual(hiddenItems[0].windowID, 102)
        XCTAssertEqual(hiddenItems[1].appName, "Raycast")
        XCTAssertEqual(hiddenItems[1].section, .hidden)
        XCTAssertEqual(hiddenItems[1].windowID, 101)

        let allItems = MenuBarWindowScanner.filterStatusItems(
            from: windows,
            separatorMinX: separatorX,
            ownPID: ownPID,
            excludedWindowIDs: [108],
            hiddenOnly: false
        )
        XCTAssertEqual(allItems.count, 3)
        XCTAssertEqual(allItems.last?.appName, "ControlCenter")
        XCTAssertEqual(allItems.last?.section, .visible)
    }

    func testWindowScannerExcludesBarveilControlCenterProxiedStatusItemsOnMacOS26() {
        let statusLayer = MenuBarWindowScanner.statusWindowLevel
        let controlCenterPID: pid_t = 3120
        let ownPID: pid_t = 9999

        let windows: [RawStatusWindowInfo] = [
            RawStatusWindowInfo(
                windowID: 201,
                ownerPID: controlCenterPID,
                ownerName: "Control Center",
                windowName: "com.barveil.app.separator",
                layer: statusLayer,
                bounds: CGRect(x: 900, y: 0, width: 30, height: 33),
                bundleIdentifier: "com.apple.controlcenter"
            ),
            RawStatusWindowInfo(
                windowID: 202,
                ownerPID: controlCenterPID,
                ownerName: "Control Center",
                windowName: "com.barveil.proxy.1234",
                layer: statusLayer,
                bounds: CGRect(x: 860, y: 0, width: 34, height: 33),
                bundleIdentifier: "com.apple.controlcenter"
            ),
            RawStatusWindowInfo(
                windowID: 203,
                ownerPID: controlCenterPID,
                ownerName: "Control Center",
                windowName: "Item-0",
                layer: statusLayer,
                bounds: CGRect(x: 800, y: 0, width: 36, height: 33),
                bundleIdentifier: "com.apple.controlcenter"
            )
        ]

        let hidden = MenuBarWindowScanner.filterHiddenItems(
            from: windows,
            separatorMinX: 1100,
            ownPID: ownPID
        )
        XCTAssertEqual(hidden.count, 1)
        XCTAssertEqual(hidden[0].windowID, 203)
    }

    func testParseWindowIDSafelyHandles32BitAnd64BitSyntheticNSNumbers() {
        // Standard 32-bit window numbers (UInt32, Int, NSNumber)
        XCTAssertEqual(MenuBarWindowScanner.parseWindowID(from: UInt32(203_799)), 203_799)
        XCTAssertEqual(MenuBarWindowScanner.parseWindowID(from: NSNumber(value: Int64(203_799))), 203_799)
        XCTAssertEqual(MenuBarWindowScanner.parseWindowID(fromWindowNumber: 203_799), 203_799)

        // macOS 26+ 64-bit synthetic windowNumber with embedded lower 32-bit CGWindowID
        let syntheticWithPayload: Int64 = (Int64(1) << 32) | Int64(203_783)
        XCTAssertEqual(MenuBarWindowScanner.parseWindowID(from: NSNumber(value: syntheticWithPayload)), 203_783)
        XCTAssertEqual(MenuBarWindowScanner.parseWindowID(fromWindowNumber: Int(syntheticWithPayload)), 203_783)

        // macOS 26+ 64-bit pure high-bit sentinel (low 32 bits == 0) -> safely returns nil without crashing
        let syntheticSentinel: Int64 = Int64(2) << 32
        XCTAssertNil(MenuBarWindowScanner.parseWindowID(from: NSNumber(value: syntheticSentinel)))
        XCTAssertNil(MenuBarWindowScanner.parseWindowID(fromWindowNumber: Int(syntheticSentinel)))

        // Invalid / zero / negative / boolean / float values -> safely nil
        XCTAssertNil(MenuBarWindowScanner.parseWindowID(from: NSNumber(value: 0)))
        XCTAssertNil(MenuBarWindowScanner.parseWindowID(from: NSNumber(value: -42)))
        XCTAssertNil(MenuBarWindowScanner.parseWindowID(from: NSNumber(value: true)))
        XCTAssertNil(MenuBarWindowScanner.parseWindowID(from: NSNumber(value: 12.5)))
        XCTAssertNil(MenuBarWindowScanner.parseWindowID(from: "203799"))

        // End-to-end raw CGWindowList dictionary parsing with 64-bit NSNumber window ID
        let rawEntry: [String: Any] = [
            kCGWindowNumber as String: NSNumber(value: syntheticWithPayload),
            kCGWindowOwnerPID as String: NSNumber(value: Int32(3120)),
            kCGWindowLayer as String: NSNumber(value: MenuBarWindowScanner.statusWindowLevel),
            kCGWindowOwnerName as String: "Control Center",
            kCGWindowName as String: "Item-0",
            kCGWindowBounds as String: CGRect(x: 900, y: 0, width: 32, height: 33).dictionaryRepresentation,
            kCGWindowAlpha as String: NSNumber(value: 1.0),
            kCGWindowIsOnscreen as String: NSNumber(value: true)
        ]
        let parsed = MenuBarWindowScanner.parseRawWindowInfo(from: rawEntry) { _ in "com.example.app" }
        XCTAssertEqual(parsed?.windowID, 203_783)
        XCTAssertEqual(parsed?.ownerPID, 3120)
        XCTAssertEqual(parsed?.bundleIdentifier, "com.example.app")
    }

    func testFloatingBarLayoutAnchorsSixPointsBelowButtonCentered() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let anchor = CGRect(x: 1100, y: 944, width: 28, height: 24)
        let panelSize = CGSize(width: 240, height: 40)

        let result = FloatingBarLayout.panelFrame(
            anchorFrame: anchor,
            panelSize: panelSize,
            screenFrame: screen
        )

        // Centered around anchor.midX = 1114 -> x = 1114 - 120 = 994
        XCTAssertEqual(result.minX, 994)
        // 6pt below anchor.minY (944) -> top = 938, minY = 938 - 40 = 898
        XCTAssertEqual(result.maxY, anchor.minY - 6)
        XCTAssertEqual(result.minY, 898)
        XCTAssertEqual(result.size, panelSize)
    }

    func testFloatingBarLayoutClampsRightEdgeOverflow() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Button near far right edge
        let anchor = CGRect(x: 1400, y: 900, width: 24, height: 24)
        let panelSize = CGSize(width: 300, height: 40)

        let result = FloatingBarLayout.panelFrame(
            anchorFrame: anchor,
            panelSize: panelSize,
            screenFrame: screen,
            spacing: 6,
            edgeInset: 8
        )

        XCTAssertEqual(result.maxX, screen.maxX - 8)
        XCTAssertEqual(result.minX, 1132)
        XCTAssertEqual(result.maxY, anchor.minY - 6)
    }

    func testFloatingBarLayoutClampsLeftEdgeOverflowAndSecondaryDisplayOffset() {
        // Secondary display offset to the left (-1920 .. 0)
        let screen = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let anchor = CGRect(x: -1900, y: 1055, width: 24, height: 24)
        let panelSize = CGSize(width: 260, height: 40)

        let result = FloatingBarLayout.panelFrame(
            anchorFrame: anchor,
            panelSize: panelSize,
            screenFrame: screen,
            spacing: 6,
            edgeInset: 8
        )

        XCTAssertEqual(result.minX, screen.minX + 8)
        XCTAssertEqual(result.maxY, anchor.minY - 6)
    }

    @MainActor
    func testClickForwarderUsesAccessibilityFirst() async {
        let item = MenuBarItem(
            id: "com.example.app:1",
            bundleIdentifier: "com.example.app",
            appName: "Example",
            section: .hidden,
            windowID: 1,
            frame: CGRect(x: 900, y: 0, width: 24, height: 24),
            pid: 555
        )
        var didExpand = false
        let forwarder = FloatingBarClickForwarder(
            accessibilityTrigger: { _, button in button == .left },
            syntheticClickPerformer: { _, _ in XCTFail("Should not invoke synthetic click when AX succeeds"); return false },
            expandSettleNanoseconds: 0
        )

        let result = await forwarder.forwardClick(
            on: item,
            button: .left,
            temporarilyExpand: { didExpand = true },
            resolveUpdatedFrame: { item.frame },
            collapseAfterMenuClosed: {}
        )

        XCTAssertEqual(result, .forwardedViaAccessibility)
        XCTAssertFalse(didExpand)
    }

    @MainActor
    func testClickForwarderFallsBackToExpandClickAndCursorWarp() async {
        let item = MenuBarItem(
            id: "com.example.app:2",
            bundleIdentifier: "com.example.app",
            appName: "Example",
            section: .hidden,
            windowID: 2,
            frame: CGRect(x: 900, y: 0, width: 24, height: 24),
            pid: 556
        )

        let originalCursor = CGPoint(x: 500, y: 400)
        var events: [String] = []
        var clickedPoint: CGPoint?
        var warpedPoint: CGPoint?

        let forwarder = FloatingBarClickForwarder(
            accessibilityTrigger: { _, _ in
                events.append("ax_attempt")
                return false
            },
            syntheticClickPerformer: { point, button in
                events.append("synthetic_\(button)")
                clickedPoint = point
                return true
            },
            cursorLocationReader: { originalCursor },
            cursorWarper: { point in
                events.append("warp_back")
                warpedPoint = point
            },
            expandSettleNanoseconds: 0
        )

        let result = await forwarder.forwardClick(
            on: item,
            button: .right,
            temporarilyExpand: { events.append("expand") },
            resolveUpdatedFrame: { CGRect(x: 1000, y: 0, width: 20, height: 24) },
            collapseAfterMenuClosed: { events.append("collapse") }
        )

        XCTAssertEqual(result, .forwardedViaSyntheticClick)
        XCTAssertEqual(events, ["ax_attempt", "expand", "synthetic_right", "warp_back"])
        XCTAssertEqual(clickedPoint, CGPoint(x: 1010, y: 12))
        XCTAssertEqual(warpedPoint, originalCursor)
    }

    @MainActor
    func testClickForwarderOnlyCollapsesOnEscapeKeyAndRemovesMonitorSynchronously() async throws {
        let item = MenuBarItem(
            id: "com.example.app:esc",
            bundleIdentifier: "com.example.app",
            appName: "Example",
            section: .hidden,
            windowID: 10,
            frame: CGRect(x: 900, y: 0, width: 24, height: 24),
            pid: 557
        )

        var capturedHandler: ((NSEvent) -> Void)?
        var installedCount = 0
        let removedCount = OSAllocatedUnfairLock(initialState: 0)
        var collapseCount = 0

        let forwarder = FloatingBarClickForwarder(
            accessibilityTrigger: { _, _ in false },
            syntheticClickPerformer: { _, _ in true },
            cursorLocationReader: { CGPoint(x: 100, y: 100) },
            cursorWarper: { _ in },
            monitorInstaller: { _, handler in
                installedCount += 1
                capturedHandler = handler
                return "mock-monitor-token"
            },
            monitorRemover: { _ in
                removedCount.withLock { $0 += 1 }
            },
            expandSettleNanoseconds: 0,
            collapseGraceNanoseconds: 0
        )

        let result = await forwarder.forwardClick(
            on: item,
            button: .left,
            temporarilyExpand: {},
            resolveUpdatedFrame: { item.frame },
            collapseAfterMenuClosed: { collapseCount += 1 }
        )
        XCTAssertEqual(result, .forwardedViaSyntheticClick)
        XCTAssertEqual(installedCount, 1)
        XCTAssertEqual(removedCount.withLock { $0 }, 0)

        let handler = try XCTUnwrap(capturedHandler)

        // Non-Escape keyDown (e.g. 'a' keyCode 0, Return keyCode 36) MUST NOT collapse or remove monitor.
        let letterEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "a",
            charactersIgnoringModifiers: "a",
            isARepeat: false,
            keyCode: 0
        ))
        let returnEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        ))
        handler(letterEvent)
        handler(returnEvent)
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(removedCount.withLock { $0 }, 0)
        XCTAssertEqual(collapseCount, 0)

        // Escape keyDown (keyCode 53) MUST synchronously remove monitor and trigger collapse exactly once even if fired twice.
        let escEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        ))
        handler(escEvent)
        XCTAssertEqual(removedCount.withLock { $0 }, 1, "Monitor must be removed synchronously on first Escape event")
        handler(escEvent)
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(removedCount.withLock { $0 }, 1)
        XCTAssertEqual(collapseCount, 1, "Duplicate events must not fire collapseHandler twice")
    }

    @MainActor
    func testClickForwarderCancelsPreviousInFlightClickOnRapidSecondClick() async {
        let firstItem = MenuBarItem(
            id: "com.example.first:1",
            bundleIdentifier: "com.example.first",
            appName: "First",
            section: .hidden,
            windowID: 11,
            frame: CGRect(x: 800, y: 0, width: 24, height: 24),
            pid: 601
        )
        let secondItem = MenuBarItem(
            id: "com.example.second:2",
            bundleIdentifier: "com.example.second",
            appName: "Second",
            section: .hidden,
            windowID: 12,
            frame: CGRect(x: 840, y: 0, width: 24, height: 24),
            pid: 602
        )

        var clickedPoints: [CGPoint] = []
        let forwarder = FloatingBarClickForwarder(
            accessibilityTrigger: { _, _ in false },
            syntheticClickPerformer: { point, _ in
                clickedPoints.append(point)
                return true
            },
            cursorLocationReader: { CGPoint(x: 50, y: 50) },
            cursorWarper: { _ in },
            monitorInstaller: { _, _ in "token" },
            monitorRemover: { _ in },
            expandSettleNanoseconds: 120_000_000,
            collapseGraceNanoseconds: 0
        )

        let firstTask = Task { @MainActor in
            await forwarder.forwardClick(
                on: firstItem,
                button: .left,
                temporarilyExpand: {},
                resolveUpdatedFrame: { firstItem.frame },
                collapseAfterMenuClosed: {}
            )
        }

        // Let the first task enter its settle sleep, then rapidly click a second icon.
        try? await Task.sleep(nanoseconds: 25_000_000)

        let secondResult = await forwarder.forwardClick(
            on: secondItem,
            button: .left,
            temporarilyExpand: {},
            resolveUpdatedFrame: { secondItem.frame },
            collapseAfterMenuClosed: {}
        )
        let firstResult = await firstTask.value

        XCTAssertEqual(firstResult, .cancelled)
        XCTAssertEqual(secondResult, .forwardedViaSyntheticClick)
        XCTAssertEqual(clickedPoints, [CGPoint(x: 852, y: 12)])
    }

    @MainActor
    func testFloatingBarControllerRapidToggleCancellationRestoresHiddenState() async throws {
        let engine = LegacyMenuBarEngine(stateMachine: LegacyHidingStateMachine(isHidden: true))
        XCTAssertTrue(engine.isHidden)

        var presentedCount = 0
        let offDisplayHiddenItem = MenuBarItem(
            id: "com.example.hidden:99",
            bundleIdentifier: "com.example.hidden",
            appName: "HiddenApp",
            section: .hidden,
            windowID: 99,
            frame: CGRect(x: -200, y: 0, width: 24, height: 24),
            pid: 700
        )

        let controller = FloatingBarController(
            screenRecordingGrantedProvider: { true },
            toggleFrameProvider: { _ in CGRect(x: 1100, y: 944, width: 28, height: 24) },
            hiddenItemsScanner: { _, _ in [offDisplayHiddenItem] },
            rawWindowsProvider: { [] },
            captureBatchPerformer: { items, _ in
                try? await Task.sleep(nanoseconds: 100_000_000)
                return FloatingBarCaptureBatch(
                    items: items.map {
                        CapturedMenuBarItem(
                            item: $0,
                            snapshot: nil,
                            fallbackIcon: NSImage(),
                            usedFallback: true
                        )
                    },
                    needsScreenRecordingPermission: false
                )
            },
            panelPresenter: { _, _, _, _ in
                presentedCount += 1
            },
            expandSettleStepNanoseconds: 40_000_000
        )

        // First toggle begins temporary expansion for off-display capture.
        controller.toggle(for: engine, onOpenSettings: {})
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertFalse(engine.isHidden, "Engine should be temporarily expanded while waiting to capture")

        // Second rapid toggle cancels the in-flight showTask.
        controller.toggle(for: engine, onOpenSettings: {})
        try await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertTrue(engine.isHidden, "Cancelling showTask must restore engine to hidden state via defer")
        XCTAssertEqual(presentedCount, 0, "Cancelled showTask must not present a stale floating bar panel")
        XCTAssertFalse(controller.isShowingInFlight)
    }
}
