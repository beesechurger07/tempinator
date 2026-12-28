// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Tempinator",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Tempinator",
            path: "Sources/Tempinator",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
            ]
        )
    ]
)
