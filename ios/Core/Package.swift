// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BitChordCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BitChordCore", targets: ["BitChordCore"]),
    ],
    targets: [
        .target(name: "BitChordCore"),
        .testTarget(name: "BitChordCoreTests", dependencies: ["BitChordCore"]),
    ]
)
