// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AstronomyEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AstronomyEngine", targets: ["AstronomyEngine"])
    ],
    targets: [
        .target(name: "CSGP4", exclude: ["LICENSE.txt"], publicHeadersPath: "include"),
        .target(name: "AstronomyEngine", dependencies: ["CSGP4"]),
        .testTarget(
            name: "AstronomyEngineTests",
            dependencies: ["AstronomyEngine"],
            resources: [.copy("Fixtures/stellar-reference.json")]
        )
    ],
    swiftLanguageModes: [.v6]
)
