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

let features = [
  "ArkoBrowsing",
  "ArkoDuo",
  "ArkoWeb",
  "ArkoSearch",
  "ArkoStart",
  "ArkoDeck",
  "ArkoLibrary",
  "ArkoPageMenu",
  "ArkoSettings",
  "ArkoOnboarding",
]

let phonon: Target.Dependency = .product(name: "ptts", package: "xn-ptts")

let featureDependencies: [String: [Target.Dependency]] = [
  "ArkoBrowsing": ["ArkoWeb"],
  "ArkoDuo": ["ArkoWeb"],
  "ArkoWeb": ["ArkoSystem", phonon],
]

let packageProducts: [Product] = (["ArkoDesign", "ArkoShell", "ArkoSystem", "ArkoIntegration", "ArkoTestSupport"] + features).map { .library(name: $0, targets: [$0]) }

let coreTargets: [Target] = [
  .target(name: "ArkoDesign", swiftSettings: strict),
  .target(name: "ArkoShell", dependencies: ["ArkoDesign"], swiftSettings: strict),
  .target(name: "ArkoSystem", dependencies: ["ArkoDesign"], swiftSettings: strict),
  .target(name: "ArkoIntegration", dependencies: ["ArkoDesign", "ArkoShell", "ArkoSystem"], swiftSettings: strict),
]

let featureResources: [String: [Resource]] = [
  "ArkoSettings": [.process("Resources")],
]

let featureTargets: [Target] = features.map {
  .target(name: $0, dependencies: ["ArkoDesign", "ArkoShell"] + featureDependencies[$0, default: []], resources: featureResources[$0], swiftSettings: strict)
}

let testTargets: [Target] = [
  .target(name: "ArkoTestSupport", path: "Tests/ArkoTestSupport", swiftSettings: strict),
  .testTarget(name: "ArkoDesignTests", dependencies: ["ArkoDesign", "ArkoTestSupport"], swiftSettings: strict),
  .testTarget(name: "ArkoShellTests", dependencies: ["ArkoShell", "ArkoDesign", "ArkoTestSupport"], swiftSettings: strict),
  .testTarget(name: "ArkoDeckTests", dependencies: ["ArkoDeck", "ArkoShell", "ArkoDesign"], swiftSettings: strict),
  .testTarget(name: "ArkoLibraryTests", dependencies: ["ArkoLibrary", "ArkoShell", "ArkoDesign"], swiftSettings: strict),
  .testTarget(name: "ArkoSearchTests", dependencies: ["ArkoSearch", "ArkoShell", "ArkoDesign"], swiftSettings: strict),
  .testTarget(name: "ArkoStartTests", dependencies: ["ArkoStart", "ArkoShell", "ArkoDesign"], swiftSettings: strict),
  .testTarget(name: "ArkoPageMenuTests", dependencies: ["ArkoPageMenu", "ArkoShell"], swiftSettings: strict),
  .testTarget(name: "ArkoSettingsTests", dependencies: ["ArkoSettings", "ArkoShell", "ArkoTestSupport"], swiftSettings: strict),
  .testTarget(name: "ArkoOnboardingTests", dependencies: ["ArkoOnboarding", "ArkoShell"], swiftSettings: strict),
  .testTarget(name: "ArkoSystemTests", dependencies: ["ArkoSystem", "ArkoIntegration", "ArkoShell", "ArkoTestSupport"], swiftSettings: strict),
  .testTarget(name: "ArkoWebTests", dependencies: ["ArkoWeb", "ArkoShell", "ArkoTestSupport"], swiftSettings: strict),
  .testTarget(name: "ArkoDuoTests", dependencies: ["ArkoDuo", "ArkoShell", "ArkoDesign"], swiftSettings: strict),
  .testTarget(name: "ArkoBrowsingTests", dependencies: ["ArkoBrowsing", "ArkoWeb", "ArkoDesign"], swiftSettings: strict),
]

let packageDependencies: [Package.Dependency] = [.package(url: "https://github.com/gradium-ai/xn-ptts.git", exact: "0.7.1")]

let package = Package(
  name: "ArkoUI",
  platforms: [.iOS("26.0"), .macOS("27.0")],
  products: packageProducts,
  dependencies: packageDependencies,
  targets: coreTargets + featureTargets + testTargets
)
