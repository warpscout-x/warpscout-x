// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WarpScout",
    platforms: [.iOS(.v17)],
    products: [.library(name: "WarpScout", targets: ["WarpScout"])],
    targets: [
        .binaryTarget(name: "WarpScoutCore", path: "WarpScoutCore.xcframework"),
        .target(
            name: "WarpScout",
            dependencies: ["WarpScoutCore"],
            linkerSettings: [.linkedFramework("CoreFoundation")]
        ),
    ]
)
