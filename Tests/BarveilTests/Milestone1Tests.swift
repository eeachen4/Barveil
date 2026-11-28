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

    func testFullDiskAccessProbePathsPrioritizeTCCAndControlCenterPlist() {
        let paths = PermissionManager.fullDiskAccessProbePaths(homeDirectory: "/Users/tester")
        XCTAssertTrue(paths.contains("/Library/Application Support/com.apple.TCC/TCC.db"))
        XCTAssertTrue(paths.contains("/Users/tester/Library/Preferences/com.apple.controlcenter.plist"))
    }

    func testCheckFullDiskAccessDistinguishesGrantedDeniedAndUnknown() {
        let grantedManager = PermissionManager(
            homeDirectoryProvider: { "/Users/tester" },
            pathProbe: { path in
                if path == "/Library/Application Support/com.apple.TCC/TCC.db" {
                    return .readable
                }
                if path.hasSuffix("com.apple.controlcenter.plist") {
                    return .readable
                }
                return .notFound
            }
        )
        XCTAssertEqual(grantedManager.checkFullDiskAccess(), .granted)

        // Fresh macOS without Safari bookmarks: TCC.db denied must report `.denied`, not `.unknown`.
        let deniedFreshInstallManager = PermissionManager(
            homeDirectoryProvider: { "/Users/tester" },
            pathProbe: { path in
                if path == "/Library/Application Support/com.apple.TCC/TCC.db" {
                    return .permissionDenied
                }
                if path.hasSuffix("com.apple.controlcenter.plist") {
                    return .readable
                }
                return .notFound
            }
        )
        XCTAssertEqual(deniedFreshInstallManager.checkFullDiskAccess(), .denied)

        // Control Center plist alone readable when TCC.db is absent (e.g., non-standard environment) reports `.granted`.
        let controlCenterOnlyGranted = PermissionManager(
            homeDirectoryProvider: { "/Users/tester" },
            pathProbe: { path in
                if path.hasSuffix("com.apple.controlcenter.plist") {
                    return .readable
                }
                return .notFound
            }
        )
        XCTAssertEqual(controlCenterOnlyGranted.checkFullDiskAccess(), .granted)

        // All probe paths missing -> `.unknown`.
        let unknownManager = PermissionManager(
            homeDirectoryProvider: { "/Users/tester" },
            pathProbe: { _ in .notFound }
        )
        XCTAssertEqual(unknownManager.checkFullDiskAccess(), .unknown)
    }
}
