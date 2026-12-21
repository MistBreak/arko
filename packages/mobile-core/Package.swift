// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ArkoMobileCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ArdiaCoreKit", targets: ["ArdiaCoreKit"]),
    ],
    targets: [
        .binaryTarget(name: "ArkoMobileFFI", path: "ArkoMobileFFI.xcframework"),
        .target(
            name: "ArkoMobile",
            dependencies: ["ArkoMobileFFI"],
            path: "Sources/ArkoMobile",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("Security")]
        ),
        .target(
            name: "ArdiaCoreKit",
            dependencies: ["ArkoMobile"],
            path: "Sources/ArdiaCoreKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ArdiaCoreKitTests",
            dependencies: ["ArdiaCoreKit"],
            path: "Tests/ArdiaCoreKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
