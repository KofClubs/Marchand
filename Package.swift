// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Marchand",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SolarCore", targets: ["SolarCore"]),
        .executable(name: "marchand", targets: ["Marchand"]),
    ],
    targets: [
        .target(name: "SolarCore"),
        .target(name: "WallpaperCore", dependencies: ["SolarCore"]),
        .executableTarget(name: "Marchand", dependencies: ["SolarCore", "WallpaperCore"]),
        .testTarget(name: "SolarCoreTests", dependencies: ["SolarCore"]),
        .testTarget(name: "WallpaperCoreTests", dependencies: ["WallpaperCore", "SolarCore"]),
        .testTarget(name: "MarchandTests", dependencies: ["Marchand", "SolarCore", "WallpaperCore"]),
    ]
)
