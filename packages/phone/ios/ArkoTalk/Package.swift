// swift-tools-version:6.2
import PackageDescription

let package = Package(
  name: "ArkoTalk",
  platforms: [.iOS("26.0"), .macOS("27.0")],
  products: [
    .library(name: "ArkoTalk", targets: ["ArkoTalk"]),
  ],
  dependencies: [
    .package(url: "https://github.com/gradium-ai/xn-ptts.git", exact: "0.7.1"),
  ],
  targets: [
    .target(name: "ArkoTalk", dependencies: [.product(name: "ptts", package: "xn-ptts")]),
  ]
)
