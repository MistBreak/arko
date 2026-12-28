// swift-tools-version:6.2
import PackageDescription

let strict: [SwiftSetting] = [
  .swiftLanguageMode(.v6),
  .defaultIsolation(MainActor.self),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("ExistentialAny"),
  .treatAllWarnings(as: .error),
]

let ui = ["ArkoDesign", "ArkoShell", "ArkoSystem", "ArkoWeb", "ArkoDeck", "ArkoLibrary", "ArkoSettings", "ArkoOnboarding"]

let package = Package(
  name: "ArkoRuntime",
  platforms: [.iOS("26.0")],
  products: [.library(name: "ArkoRuntime", targets: ["ArkoRuntime"])],
  dependencies: [
    .package(path: "../ArkoUI"),
    .package(path: "../../../packages/mobile-core"),
  ],
  targets: [
    .target(
      name: "ArkoRuntime",
      dependencies: ui.map { .product(name: $0, package: "ArkoUI") } + [.product(name: "ArdiaCoreKit", package: "mobile-core")],
      swiftSettings: strict
    ),
    .testTarget(
      name: "ArkoRuntimeTests",
      dependencies: ["ArkoRuntime", .product(name: "ArdiaCoreKit", package: "mobile-core"), .product(name: "ArkoTestSupport", package: "ArkoUI")] + ui.map { .product(name: $0, package: "ArkoUI") },
      swiftSettings: strict
    ),
  ]
)
