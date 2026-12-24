// swift-tools-version:5.9
import PackageDescription

// CryptoKit covers Apple platforms; swift-crypto is the same API for running the tests on Linux.
let package = Package(
    name: "Core",
    platforms: [.iOS("16.4"), .macOS(.v13)],
    products: [
        .library(name: "NavCore", targets: ["NavCore"]),
        .library(name: "BandLink", targets: ["BandLink"]),
        .library(name: "BandMap", targets: ["BandMap"]),
    ],
    dependencies: [.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0")],
    targets: [
        .target(name: "NavCore", resources: [.copy("Resources/styles"), .copy("Resources/islands.geojson"), .copy("Resources/expressways.json")]),
        .target(name: "BandLink", dependencies: [
            .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
        ]),
        // What the Band shows: the words and the map.
        .target(name: "BandMap", dependencies: ["NavCore", "BandLink", "CZlib"], resources: [.copy("Resources/letters.bin")]),
        .systemLibrary(name: "CZlib"),
        // Draws a ride as pictures, to look at the map without a phone or a Band.
        .executableTarget(name: "MapPreview", dependencies: ["BandMap"]),
        // Deterministic transport experiments for local and GitHub Actions runs.
        .executableTarget(name: "LatencyBench", dependencies: ["BandLink"]),
        .testTarget(name: "NavCoreTests", dependencies: ["NavCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "BandLinkTests", dependencies: ["BandLink"]),
        .testTarget(name: "BandMapTests", dependencies: ["BandMap"], resources: [.copy("Fixtures")]),
    ]
)
