import AppKit
import Carbon
import Foundation
import XCTest
@testable import BarveilCore

final class Milestone2Tests: XCTestCase {
    func testEngineRouterBoundaryVersions() {
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 14), .legacy)
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 25), .legacy)
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 26), .legacy)
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 27), .modern)
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 30), .modern)
    }

    func testLegacyStateMachineCollapseExpandAndSymbols() {
        var machine = LegacyHidingStateMachine()
        XCTAssertFalse(machine.isHidden)
        XCTAssertEqual(machine.separatorLength, NSStatusItem.variableLength)
        XCTAssertEqual(machine.toggleSymbolName, "chevron.right")

        XCTAssertTrue(machine.toggle())
        XCTAssertTrue(machine.isHidden)
        XCTAssertEqual(machine.separatorLength, 10_000)
        XCTAssertEqual(machine.toggleSymbolName, "chevron.left")

        XCTAssertFalse(machine.toggle())
        XCTAssertFalse(machine.isHidden)
        XCTAssertEqual(machine.separatorLength, NSStatusItem.variableLength)
        XCTAssertEqual(machine.toggleSymbolName, "chevron.right")
    }

    func testLegacyStateMachineExternalDisplayAutoExpandAndRestore() {
        var machine = LegacyHidingStateMachine(isHidden: true, autoExpandOnExternalDisplay: true)
        XCTAssertTrue(machine.isHidden)

        // Switched to external non-notch display -> should expand automatically.
        let expanded = machine.handleScreenParametersChanged(hasNotch: false)
        XCTAssertTrue(expanded)
        XCTAssertFalse(machine.isHidden)
        XCTAssertTrue(machine.isSuspendedForExternalDisplay)
        XCTAssertEqual(machine.separatorLength, NSStatusItem.variableLength)

        // Returned to notched built-in display -> should re-hide automatically.
        let rehidden = machine.handleScreenParametersChanged(hasNotch: true)
        XCTAssertTrue(rehidden)
        XCTAssertTrue(machine.isHidden)
        XCTAssertFalse(machine.isSuspendedForExternalDisplay)
        XCTAssertEqual(machine.separatorLength, 10_000)
    }

    func testLegacyStateMachineExternalDisplayAutoExpandDisabled() {
        var machine = LegacyHidingStateMachine(isHidden: true, autoExpandOnExternalDisplay: false)
        let changed = machine.handleScreenParametersChanged(hasNotch: false)
        XCTAssertFalse(changed)
        XCTAssertTrue(machine.isHidden)
        XCTAssertEqual(machine.separatorLength, 10_000)
    }

    func testLegacyStateMachineAutoCollapseConditions() {
        var machine = LegacyHidingStateMachine(isHidden: false, autoCollapseEnabled: true)
        let menuBarMinY: CGFloat = 1050

        // Cursor inside menu bar -> do not schedule auto-collapse.
        XCTAssertFalse(machine.shouldScheduleAutoCollapse(mouseLocation: CGPoint(x: 800, y: 1060), menuBarMinY: menuBarMinY))
        // Cursor left menu bar -> schedule auto-collapse.
        XCTAssertTrue(machine.shouldScheduleAutoCollapse(mouseLocation: CGPoint(x: 800, y: 900), menuBarMinY: menuBarMinY))

        // Already hidden -> do not schedule.
        machine.setHidden(true)
        XCTAssertFalse(machine.shouldScheduleAutoCollapse(mouseLocation: CGPoint(x: 800, y: 900), menuBarMinY: menuBarMinY))

        // Disabled -> do not schedule.
        machine.setHidden(false)
        machine.autoCollapseEnabled = false
        XCTAssertFalse(machine.shouldScheduleAutoCollapse(mouseLocation: CGPoint(x: 800, y: 900), menuBarMinY: menuBarMinY))
    }

    func testLegacyStateMachineRestoreAllOnExit() {
        var machine = LegacyHidingStateMachine(isHidden: true)
        XCTAssertEqual(machine.separatorLength, 10_000)

        machine.restoreAllOnExit()
        XCTAssertFalse(machine.isHidden)
        XCTAssertFalse(machine.isSuspendedForExternalDisplay)
        XCTAssertEqual(machine.separatorLength, NSStatusItem.variableLength)
    }

    func testDefaultHotkeyDescriptor() throws {
        let hotkey = HotkeyDescriptor.defaultToggle
        XCTAssertEqual(hotkey.keyCode, UInt32(kVK_ANSI_H))
        XCTAssertEqual(hotkey.modifiers, UInt32(controlKey | optionKey))
        XCTAssertEqual(hotkey.displayString, "⌃⌥H")

        let encoded = try JSONEncoder().encode(hotkey)
        let decoded = try JSONDecoder().decode(HotkeyDescriptor.self, from: encoded)
        XCTAssertEqual(decoded, hotkey)
    }

    func testLegacyFallbackFilterUsesAXExtrasWhenTrustedAndPreservesSections() {
        let candidates: [RunningAppCandidate] = [
            RunningAppCandidate(pid: 10, bundleIdentifier: "com.barveil.app", appName: "Barveil", policy: .accessory),
            RunningAppCandidate(pid: 11, bundleIdentifier: "com.apple.Safari", appName: "Safari", policy: .regular, bundlePath: "/Applications/Safari.app"),
            RunningAppCandidate(pid: 12, bundleIdentifier: "com.raycast.macos", appName: "Raycast", policy: .accessory, bundlePath: "/Applications/Raycast.app"),
            RunningAppCandidate(pid: 13, bundleIdentifier: "com.tinyspeck.slackmacgap", appName: "Slack", policy: .regular, bundlePath: "/Applications/Slack.app"),
            RunningAppCandidate(pid: 14, bundleIdentifier: "com.apple.daemon", appName: "Daemon", policy: .accessory, bundlePath: "/System/Library/CoreServices/Daemon.app")
        ]

        // Only Raycast (pid 12) and Slack (pid 13) expose AXExtrasMenuBar children; Safari does not.
        let items = LegacyMenuBarEngine.filterFallbackMenuBarApps(
            candidates: candidates,
            ownBundleID: "com.barveil.app",
            isAccessibilityTrusted: true,
            hasExtrasMenuBar: { pid in pid == 12 || pid == 13 },
            knownMenuBarBundleIDs: ["com.apple.Safari"],
            savedSections: [
                "com.raycast.macos": .hidden,
                "com.tinyspeck.slackmacgap": .alwaysHidden
            ]
        )

        XCTAssertEqual(items.map(\.bundleIdentifier), ["com.raycast.macos", "com.tinyspeck.slackmacgap"])
        XCTAssertEqual(items.first(where: { $0.bundleIdentifier == "com.raycast.macos" })?.section, .hidden)
        XCTAssertEqual(items.first(where: { $0.bundleIdentifier == "com.tinyspeck.slackmacgap" })?.section, .alwaysHidden)
    }

    func testLegacyFallbackFilterUsesHistoricalWhitelistWithoutAXAndDoesNotDumpAllApps() {
        let candidates: [RunningAppCandidate] = [
            RunningAppCandidate(pid: 20, bundleIdentifier: "com.apple.Safari", appName: "Safari", policy: .regular),
            RunningAppCandidate(pid: 21, bundleIdentifier: "com.apple.Notes", appName: "Notes", policy: .regular),
            RunningAppCandidate(pid: 22, bundleIdentifier: "com.raycast.macos", appName: "Raycast", policy: .accessory),
            RunningAppCandidate(pid: 23, bundleIdentifier: "com.linear.app", appName: "Linear", policy: .regular),
            RunningAppCandidate(pid: 24, bundleIdentifier: "com.spotify.client", appName: "Spotify", policy: .regular)
        ]

        let items = LegacyMenuBarEngine.filterFallbackMenuBarApps(
            candidates: candidates,
            ownBundleID: "com.barveil.app",
            isAccessibilityTrusted: false,
            hasExtrasMenuBar: { _ in
                XCTFail("Should not query AX when Accessibility is untrusted")
                return false
            },
            knownMenuBarBundleIDs: ["com.raycast.macos"],
            savedSections: ["com.linear.app": .hidden],
            proxyTargetBundleIDs: ["com.spotify.client"]
        )

        XCTAssertEqual(
            items.map(\.bundleIdentifier),
            ["com.linear.app", "com.raycast.macos", "com.spotify.client"]
        )
        XCTAssertEqual(items.first(where: { $0.bundleIdentifier == "com.linear.app" })?.section, .hidden)
        XCTAssertEqual(items.first(where: { $0.bundleIdentifier == "com.raycast.macos" })?.section, .visible)
        XCTAssertEqual(items.first(where: { $0.bundleIdentifier == "com.spotify.client" })?.section, .visible)
    }
}
