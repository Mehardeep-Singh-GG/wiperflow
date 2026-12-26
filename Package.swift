// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WiperFlow",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "WiperFlowCore", targets: ["WiperFlowCore"]),
        .executable(name: "WiperFlow", targets: ["WiperFlow"])
    ],
    targets: [
        .target(
            name: "WiperFlowCore",
            path: "Sources/WiperFlowCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("Speech"),
                .linkedFramework("Vision"),
                .linkedFramework("EventKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit"),
                .linkedFramework("FoundationModels", .when(platforms: [.macOS]))
            ]
        ),
        .executableTarget(
            name: "WiperFlow",
            dependencies: ["WiperFlowCore"],
            path: "Sources/WiperFlow"
        ),
        .testTarget(
            name: "WiperFlowTests",
            dependencies: ["WiperFlowCore"],
            path: "Tests/WiperFlowTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
