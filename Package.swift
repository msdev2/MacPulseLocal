// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MacPulseLocal",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacPulseLocal", targets: ["MacPulseLocal"])
    ],
    targets: [
        .executableTarget(
            name: "MacPulseLocal",
            path: "Sources/MacPulseLocal"
        ),
        .testTarget(
            name: "MacPulseLocalTests",
            dependencies: ["MacPulseLocal"],
            path: "Tests/MacPulseLocalTests"
        )
    ]
)
