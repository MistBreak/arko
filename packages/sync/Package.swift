// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "ArkoSyncCore",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .library(name: "ArkoSyncCore", targets: ["ArkoSyncCore"]),
    .library(name: "ArkoCoreRS", targets: ["ArkoCoreRS"]),
    .executable(name: "legacy-migration", targets: ["LegacyMigrationTool"]),
  ],
  targets: [
    .binaryTarget(name: "ArkoCoreRS", path: "ios/Frameworks/ArkoCoreRS.xcframework"),
    .target(name: "ArkoSyncCore", dependencies: ["ArkoCoreRS"], path: "ios/Core"),
    .executableTarget(name: "LegacyMigrationTool", dependencies: ["ArkoSyncCore"], path: "tools/legacy-migration"),
    .testTarget(name: "ArkoSyncCoreTests", dependencies: ["ArkoSyncCore"], path: "tests", exclude: ["fixtures"]),
  ]
)
