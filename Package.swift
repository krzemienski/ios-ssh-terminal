// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SSHTerminal",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SSHTerminal",
            targets: ["SSHTerminal"]
        )
    ],
    targets: [
        .target(
            name: "SSHTerminal",
            path: "Sources/SSHTerminal"
        )
    ]
)
