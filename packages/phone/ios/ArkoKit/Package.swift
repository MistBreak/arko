// swift-tools-version:6.2
import PackageDescription

let package = Package(
  name: "ArkoKit",
  platforms: [.iOS("26.0"), .macOS("26.0")],
  products: [
    .library(name: "ArkoShared", targets: ["ArkoShared"]),
    .library(name: "ArkoSync", targets: ["ArkoSync"]),
    .library(name: "ArkoPasswords", targets: ["ArkoPasswords"]),
    .library(name: "ArkoBrowser", targets: ["ArkoBrowser"]),
    .library(name: "ArkoDesign", targets: ["ArkoDesign"]),
  ],
  dependencies: [
    .package(name: "ArkoSyncCore", path: "../../../sync"),
  ],
  targets: [
    .target(name: "ArkoShared", resources: [.copy("Scripts")]),
    .target(name: "ArkoPasswords"),
    .target(name: "ArkoSync", dependencies: ["ArkoShared", "ArkoPasswords", .product(name: "ArkoSyncCore", package: "ArkoSyncCore")]),
    .target(name: "ArkoBrowser", dependencies: ["ArkoShared", "ArkoSync"], resources: [.copy("Blocking/FilterListCatalog.json"), .copy("Blocking/Scriptlets/arko-scriptlets.js")]),
    .target(name: "ArkoDesign", dependencies: ["ArkoBrowser", "ArkoSync"]),
    .testTarget(name: "ArkoSharedTests", dependencies: ["ArkoShared"]),
    .testTarget(name: "ArkoSyncTests", dependencies: ["ArkoDesign", "ArkoSync", "ArkoPasswords", .product(name: "ArkoSyncCore", package: "ArkoSyncCore")]),
    .testTarget(name: "ArkoPasswordsTests", dependencies: ["ArkoPasswords"]),
    .testTarget(name: "ArkoBrowserTests", dependencies: ["ArkoBrowser"]),
    .testTarget(name: "ArkoDesignTests", dependencies: ["ArkoDesign"]),
  ]
)
