import AppIntents
import ArkoSystem

struct ArkoWidgetIntents: AppIntentsPackage {
  static var includedPackages: [any AppIntentsPackage.Type] { [ArkoSystemIntents.self] }
}
