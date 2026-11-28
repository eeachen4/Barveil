// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Barveil",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "BarveilCore",
            targets: ["BarveilCore"]
        ),
        .library(
            name: "BarveilUI",
            targets: ["BarveilUI"]
        ),
        .executable(
            name: "Barveil",
            targets: ["Barveil"]
        )
    ],
    targets: [
        .target(
            name: "BarveilCore",
            path: "Core",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .target(
            name: "BarveilUI",
            dependencies: ["BarveilCore"],
            path: "UI",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .executableTarget(
            name: "Barveil",
            dependencies: ["BarveilCore", "BarveilUI"],
            path: "App",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "BarveilTests",
            dependencies: ["BarveilCore", "BarveilUI"],
            path: "Tests/BarveilTests"
        )
    ]
)
