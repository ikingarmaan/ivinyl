// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "iVinyl",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "iVinyl", targets: ["iVinyl"])
    ],
    targets: [
        .target(
            name: "CMediaClassifier",
            path: "Sources/CMediaClassifier"
        ),
        .executableTarget(
            name: "iVinyl",
            dependencies: ["CMediaClassifier"],
            path: "Sources/Vinyl",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("SceneKit"),
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage")
            ]
        )
    ]
)
