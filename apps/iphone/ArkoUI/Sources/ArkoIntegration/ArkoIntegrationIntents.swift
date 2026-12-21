import AppIntents
import ArkoSystem

public nonisolated struct ArkoIntegrationIntents: AppIntentsPackage {
  public static var includedPackages: [any AppIntentsPackage.Type] { [ArkoSystemIntents.self] }
}
