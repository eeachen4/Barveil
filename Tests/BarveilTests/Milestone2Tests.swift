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
}
