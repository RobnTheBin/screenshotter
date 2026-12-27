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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .target(
            name: "ScreenshotterCore",
            path: "Sources/ScreenshotterCore"
        ),
        .executableTarget(
            name: "Screenshotter",
            dependencies: [
                "ScreenshotterCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/Screenshotter",
            linkerSettings: [
                // build_app.sh embeds Sparkle.framework here.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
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
