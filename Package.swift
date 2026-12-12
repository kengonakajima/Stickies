// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PostIt",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PostIt", targets: ["PostIt"])
    ],
    targets: [
        .executableTarget(
            name: "PostIt",
            path: "Sources/PostIt"
        )
    ]
)
