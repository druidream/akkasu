// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Akkasu",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AkkasuCore", targets: ["AkkasuCore"]),
        .executable(name: "Akkasu", targets: ["AkkasuApp"]),
        .executable(name: "akkasu-scan", targets: ["AkkasuScan"])
    ],
    targets: [
        .target(
            name: "AkkasuCore",
            path: "Akkasu/Sources",
            exclude: ["App", "Scan"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "AkkasuApp",
            dependencies: ["AkkasuCore"],
            path: "Akkasu/Sources/App"
        ),
        .executableTarget(
            name: "AkkasuScan",
            dependencies: ["AkkasuCore"],
            path: "Akkasu/Sources/Scan"
        ),
        .testTarget(
            name: "AkkasuCoreTests",
            dependencies: ["AkkasuCore"],
            path: "Akkasu/Tests"
        )
    ]
)
