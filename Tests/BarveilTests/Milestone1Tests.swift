import CoreGraphics
import Foundation
import XCTest
@testable import BarveilCore

final class Milestone1Tests: XCTestCase {
    func testEngineRouterRoutesLegacyForMacOS14Through26() {
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 14), .legacy)
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 15), .legacy)
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 26), .legacy)
    }

    func testEngineRouterRoutesModernForMacOS27AndAbove() {
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 27), .modern)
        XCTAssertEqual(EngineRouter.engineKind(forMajorVersion: 28), .modern)
    }

    @MainActor
    func testMakeEngineMatchesKindAndCapabilities() {
        let legacy = EngineRouter.makeEngine(majorVersion: 26)
        XCTAssertEqual(legacy.engineKind, .legacy)
        XCTAssertTrue(legacy.supportsFloatingBar)

        let modern = EngineRouter.makeEngine(majorVersion: 27)
        XCTAssertEqual(modern.engineKind, .modern)
        XCTAssertFalse(modern.supportsFloatingBar)
    }

    func testMenuBarItemCodableRoundTrip() throws {
        let item = MenuBarItem(
            id: "com.example.app:101",
            bundleIdentifier: "com.example.app",
            appName: "Example",
            section: .hidden,
            windowID: 101,
            frame: CGRect(x: 100, y: 0, width: 24, height: 24),
            pid: 4242,
            title: "Status"
        )
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(MenuBarItem.self, from: data)
        XCTAssertEqual(decoded, item)
    }

    func testPermissionDeepLinksAndOptionalFlags() {
        XCTAssertEqual(
            PermissionKind.accessibility.systemSettingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        XCTAssertEqual(
            PermissionKind.fullDiskAccess.systemSettingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        )
        XCTAssertEqual(
            PermissionKind.screenRecording.systemSettingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        )
        XCTAssertTrue(PermissionKind.screenRecording.isOptionalEnhancement)
        XCTAssertFalse(PermissionKind.accessibility.isOptionalEnhancement)
        XCTAssertFalse(PermissionKind.fullDiskAccess.isOptionalEnhancement)
    }
}
