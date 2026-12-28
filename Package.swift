// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kitty",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "KittyCore",
            targets: ["KittyCore"]
        ),
        .executable(
            name: "Kitty",
            targets: ["Kitty"]
        )
    ],
    targets: [
        .target(
            name: "KittyCore",
            path: "Sources/KittyCore",
            resources: [
                .copy("Resources/PlaceholderSkin"),
                .copy("Resources/Sounds")
            ]
        ),
        .executableTarget(
            name: "Kitty",
            dependencies: ["KittyCore"],
            path: "Sources/Kitty"
        ),
        .testTarget(
            name: "KittyTests",
            dependencies: ["KittyCore"],
            path: "Tests/KittyTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
