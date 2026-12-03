// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ArkoNative",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ArkoBrowserCore",
            targets: ["ArkoBrowserCore"]
        ),
        .executable(
            name: "arko-mac-host",
            targets: ["ArkoMacHost"]
        )
    ],
    targets: [
        .target(
            name: "ChromiumBridgeCpp",
            path: "Sources/ChromiumBridgeCpp",
            publicHeadersPath: "include"
        ),
        .target(
            name: "ArkoBrowserCore",
            dependencies: ["ChromiumBridgeCpp"],
            path: "Sources/ArkoBrowserCore",
            swiftSettings: [
                .interoperabilityMode(.Cxx)
            ]
        ),
        .executableTarget(
            name: "ArkoMacHost",
            dependencies: ["ArkoBrowserCore"],
            path: "Sources/ArkoMacHost",
            swiftSettings: [
                .interoperabilityMode(.Cxx)
            ]
        ),
        .testTarget(
            name: "ArkoBrowserCoreTests",
            dependencies: ["ArkoBrowserCore"],
            path: "Tests/ArkoBrowserCoreTests",
            swiftSettings: [
                .interoperabilityMode(.Cxx)
            ]
        )
    ],
    cxxLanguageStandard: .cxx20
)
