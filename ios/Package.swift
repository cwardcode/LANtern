// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LANternKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "LANternKit", targets: ["LANternKit"])],
    targets: [
        .target(name: "LANternKit"),
        .testTarget(name: "LANternKitTests", dependencies: ["LANternKit"]),
    ]
)
