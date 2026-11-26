// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Stockbar2",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "Stockbar2", targets: ["Stockbar2"]),
        .executable(name: "Stockbar2SelfTest", targets: ["Stockbar2SelfTest"])
    ],
    targets: [
        .target(
            name: "Stockbar2Core",
            path: "Sources/Stockbar2Core"
        ),
        .executableTarget(
            name: "Stockbar2",
            dependencies: ["Stockbar2Core"],
            path: "Sources/Stockbar2"
        ),
        .executableTarget(
            name: "Stockbar2SelfTest",
            dependencies: ["Stockbar2Core"],
            path: "Tests/Stockbar2SelfTest"
        )
    ]
)
