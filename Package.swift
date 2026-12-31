// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "OMLXBar",
    platforms: [.macOS(.v14)],
    targets: [
        // The widget extension is built by build.sh with Xcode; it shares Sources/Shared with the app.
        .executableTarget(name: "OMLXBar", path: "Sources", exclude: ["Widget"])
    ]
)
