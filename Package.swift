// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PasteFlow",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PasteFlow", targets: ["PasteFlow"])
    ],
    targets: [
        .executableTarget(
            name: "PasteFlow",
            path: "Sources/PasteFlow",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
