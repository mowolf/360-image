// swift-tools-version:5.9
import PackageDescription

// Helper for the App Store screenshots: renders the sample data the UI test needs and
// frames the raw Simulator screenshots with captions. Used by make-screenshots.sh.
let package = Package(
    name: "screenshot-tool",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/PanoramaCore")],
    targets: [
        .executableTarget(name: "screenshot-tool", dependencies: [.product(name: "PanoramaCore", package: "PanoramaCore")]),
    ]
)
