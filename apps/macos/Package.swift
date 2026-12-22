// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GlossaMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "GlossaCore", targets: ["GlossaCore"]),
        .executable(name: "Glossa", targets: ["GlossaApp"])
    ],
    targets: [
        .target(
            name: "GlossaCore",
            path: "Sources/GlossaCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices")
            ]
        ),
        .executableTarget(
            name: "GlossaApp",
            dependencies: ["GlossaCore"],
            path: "Sources/GlossaApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Translation"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "GlossaCoreTests",
            dependencies: ["GlossaCore"],
            path: "Tests/GlossaCoreTests"
        )
    ]
)
