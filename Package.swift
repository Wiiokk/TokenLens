// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TokenLens",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "TokenLens",
            path: "Sources/TokenLens",
            resources: [.copy("ProviderMarks"), .copy("PetArt"), .process("Translations")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "TokenLensTests", dependencies: ["TokenLens"],
                    swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
