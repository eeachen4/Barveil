import AppKit
import Foundation
import XCTest
@testable import BarveilCore

@MainActor
private final class MockStatusItemHandle: ProxyStatusItemHandle {
    var image: NSImage?
    var toolTip: String?
    var didRemove: Bool = false
    var presentedMenu: NSMenu?
    let onLeftClick: () -> Void
    let onRightClick: () -> Void

    init(onLeftClick: @escaping () -> Void, onRightClick: @escaping () -> Void) {
        self.onLeftClick = onLeftClick
        self.onRightClick = onRightClick
    }

    func presentContextMenu(_ menu: NSMenu) {
        presentedMenu = menu
    }

    func remove() {
        didRemove = true
    }
}

final class Milestone5Tests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BarveilMilestone5Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try FileManager.default.removeItem(at: tempDir)
        }
    }

    func testProxyIconConfigCodableRoundTripAllVariants() throws {
        let configs: [ProxyIconConfig] = [
            ProxyIconConfig(
                targetBundleID: "com.tinyspeck.slackmacgap",
                targetAppName: "Slack",
                customIconType: .sfSymbol("bubble.left.and.bubble.right.fill"),
                isTemplate: true,
                clickAction: .forwardToOriginal,
                isEnabled: true
            ),
            ProxyIconConfig(
                targetBundleID: "com.spotify.client",
                targetAppName: "Spotify",
                customIconType: .customImage("/tmp/custom-spotify.png"),
                isTemplate: false,
                clickAction: .activateApp,
                isEnabled: true
            ),
            ProxyIconConfig(
                targetBundleID: "com.linear",
                targetAppName: "Linear",
                customIconType: .sfSymbol("checklist"),
                isTemplate: true,
                clickAction: .openURL("linear://inbox"),
                isEnabled: false
            )
        ]

        let data = try JSONEncoder().encode(configs)
        let decoded = try JSONDecoder().decode([ProxyIconConfig].self, from: data)
        XCTAssertEqual(decoded, configs)
    }

    @MainActor
    func testProxyIconManagerRendersAndScalesCustomPNGTo18x18Pt() throws {
        // Create a non-square 96x48 PNG in tempDir to verify scaling & center-cropping.
        let pngURL = tempDir.appendingPathComponent("wide-icon.png")
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 96,
            pixelsHigh: 48,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 96, height: 48).fill()
        NSGraphicsContext.restoreGraphicsState()
        let pngData = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try pngData.write(to: pngURL)

        let importedURL = try ProxyIconManager.importCustomIconFile(from: pngURL, storageDirectory: tempDir.appendingPathComponent("Imported"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))

        let templateConfig = ProxyIconConfig(
            targetBundleID: "com.example.png",
            customIconType: .customImage(importedURL.path),
            isTemplate: true
        )
        let renderedTemplate = try XCTUnwrap(ProxyIconManager.renderIcon(for: templateConfig))
        XCTAssertEqual(renderedTemplate.size, CGSize(width: 18, height: 18))
        XCTAssertTrue(renderedTemplate.isTemplate)

        let colorConfig = ProxyIconConfig(
            targetBundleID: "com.example.png",
            customIconType: .customImage(importedURL.path),
            isTemplate: false
        )
        let renderedColor = try XCTUnwrap(ProxyIconManager.renderIcon(for: colorConfig))
        XCTAssertEqual(renderedColor.size, CGSize(width: 18, height: 18))
        XCTAssertFalse(renderedColor.isTemplate)

        let sfConfig = ProxyIconConfig(
            targetBundleID: "com.example.sf",
            customIconType: .sfSymbol("star.fill"),
            isTemplate: true
        )
        let renderedSF = try XCTUnwrap(ProxyIconManager.renderIcon(for: sfConfig))
        XCTAssertEqual(renderedSF.size, CGSize(width: 18, height: 18))
        XCTAssertTrue(renderedSF.isTemplate)
    }

    @MainActor
    func testProxyIconManagerLifecycleAutoMountAndAutoDestroy() {
        var runningApps: Set<String> = ["com.example.running"]
        var createdHandles: [UUID: MockStatusItemHandle] = [:]

        let manager = ProxyIconManager(
            statusItemFactory: { config, onLeft, onRight in
                let handle = MockStatusItemHandle(onLeftClick: onLeft, onRightClick: onRight)
                createdHandles[config.id] = handle
                return handle
            },
            runningAppsProvider: { runningApps }
        )

        let runningConfig = ProxyIconConfig(
            targetBundleID: "com.example.running",
            targetAppName: "RunningApp",
            customIconType: .sfSymbol("bolt.fill"),
            isTemplate: true
        )
        let stoppedConfig = ProxyIconConfig(
            targetBundleID: "com.example.stopped",
            targetAppName: "StoppedApp",
            customIconType: .sfSymbol("moon.fill"),
            isTemplate: true
        )

        manager.start(with: [runningConfig, stoppedConfig])
        XCTAssertEqual(manager.mountedConfigIDs, [runningConfig.id])
        XCTAssertNotNil(createdHandles[runningConfig.id])
        XCTAssertNil(createdHandles[stoppedConfig.id])

        // Target app launches -> automatically mounted.
        runningApps.insert("com.example.stopped")
        manager.handleApplicationLaunched(bundleIdentifier: "com.example.stopped")
        XCTAssertEqual(manager.mountedConfigIDs, [runningConfig.id, stoppedConfig.id])
        XCTAssertNotNil(createdHandles[stoppedConfig.id])

        // Target app terminates -> automatically destroyed.
        runningApps.remove("com.example.running")
        manager.handleApplicationTerminated(bundleIdentifier: "com.example.running")
        XCTAssertEqual(manager.mountedConfigIDs, [stoppedConfig.id])
        XCTAssertTrue(createdHandles[runningConfig.id]?.didRemove == true)

        // Stop cleans up all remaining handles.
        manager.stop()
        XCTAssertTrue(manager.mountedConfigIDs.isEmpty)
        XCTAssertTrue(createdHandles[stoppedConfig.id]?.didRemove == true)
    }

    @MainActor
    func testEventForwarderDispatchesAllClickActionsAndFallbacks() {
        var axShouldSucceed = true
        var activatedBundles: [String] = []
        var openedURLs: [URL] = []

        let forwarder = EventForwarder(
            accessibilityActionHandler: { _ in axShouldSucceed },
            appActivationHandler: { bundleID in
                activatedBundles.append(bundleID)
                return true
            },
            urlOpenHandler: { url in
                openedURLs.append(url)
                return true
            },
            runningPIDProvider: { _ in 4242 }
        )

        let forwardConfig = ProxyIconConfig(
            targetBundleID: "com.example.one",
            customIconType: .sfSymbol("circle"),
            clickAction: .forwardToOriginal
        )
        XCTAssertEqual(forwarder.handleLeftClick(for: forwardConfig), .forwardedViaAccessibility)
        XCTAssertTrue(activatedBundles.isEmpty)

        // AX failure falls back to app activation.
        axShouldSucceed = false
        XCTAssertEqual(forwarder.handleLeftClick(for: forwardConfig), .activatedApp)
        XCTAssertEqual(activatedBundles, ["com.example.one"])

        // Direct activateApp action.
        let activateConfig = ProxyIconConfig(
            targetBundleID: "com.example.two",
            customIconType: .sfSymbol("square"),
            clickAction: .activateApp
        )
        XCTAssertEqual(forwarder.handleLeftClick(for: activateConfig), .activatedApp)
        XCTAssertEqual(activatedBundles, ["com.example.one", "com.example.two"])

        // Deep link URL action.
        let urlConfig = ProxyIconConfig(
            targetBundleID: "com.example.three",
            customIconType: .sfSymbol("link"),
            clickAction: .openURL("raycast://extensions")
        )
        let urlOutcome = forwarder.handleLeftClick(for: urlConfig)
        XCTAssertEqual(urlOutcome, .openedURL(URL(string: "raycast://extensions")!))
        XCTAssertEqual(openedURLs.map(\.absoluteString), ["raycast://extensions"])

        // Context menu verification.
        let dummyTarget = NSObject()
        let menu = forwarder.makeContextMenu(
            for: forwardConfig,
            target: dummyTarget,
            changeIconAction: #selector(NSObject.description),
            restoreOriginalAction: #selector(NSObject.description),
            openSettingsAction: #selector(NSObject.description)
        )
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("Change Icon…"))
        XCTAssertTrue(titles.contains("Restore Original Icon"))
        XCTAssertTrue(titles.contains("Barveil Settings…"))
    }
}
