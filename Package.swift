// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Screenshotter",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ScreenshotterCore",
            targets: ["ScreenshotterCore"]
        ),
        .executable(
            name: "Screenshotter",
            targets: ["Screenshotter"]
        )
    ],
    targets: [
        .target(
            name: "ScreenshotterCore",
            path: "Sources/ScreenshotterCore"
        ),
        .executableTarget(
            name: "Screenshotter",
            dependencies: ["ScreenshotterCore"],
            path: "Sources/Screenshotter",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("VideoToolbox")
            ]
        ),
        .testTarget(
            name: "ScreenshotterCoreTests",
            dependencies: ["ScreenshotterCore"],
            path: "Tests/ScreenshotterCoreTests"
        )
    ]
)
