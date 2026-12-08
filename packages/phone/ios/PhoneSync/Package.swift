// swift-tools-version:6.2
import PackageDescription

let package = Package(
  name: "PhoneSync",
  platforms: [.iOS("26.0"), .macOS("27.0")],
  products: [
    .library(name: "PhoneSync", targets: ["PhoneSync"]),
  ],
  dependencies: [
    .package(name: "ArkoKit", path: "../ArkoKit"),
    .package(name: "ArkoSyncCore", path: "../../../sync"),
  ],
  targets: [
    .target(name: "PhoneSync", dependencies: [.product(name: "ArkoSync", package: "ArkoKit")]),
    .testTarget(
      name: "PhoneSyncTests",
      dependencies: [
        "PhoneSync",
        .product(name: "ArkoSync", package: "ArkoKit"),
        .product(name: "ArkoShared", package: "ArkoKit"),
        .product(name: "ArkoSyncCore", package: "ArkoSyncCore"),
      ]
    ),
  ]
)
