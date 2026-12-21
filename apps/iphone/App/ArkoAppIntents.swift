import AppIntents
import ArkoIntegration

struct ArkoAppIntents: AppIntentsPackage {
  static var includedPackages: [any AppIntentsPackage.Type] { [ArkoIntegrationIntents.self] }
}
