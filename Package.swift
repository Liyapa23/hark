// swift-tools-version: 6.0
import PackageDescription

// No dependencies on purpose: everything here is ours or Apple's.
let package = Package(
    name: "Hark",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "HarkCore", targets: ["HarkCore"])],
    targets: [
        .target(name: "HarkCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Hark", dependencies: ["HarkCore"]),
        .testTarget(name: "HarkCoreTests", dependencies: ["HarkCore"]),
    ],
    swiftLanguageModes: [.v5]
)
