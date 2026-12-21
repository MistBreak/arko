nonisolated public enum DefaultBrowserCopy {
  public static let title = "Make Arko your default browser"
  public static let subtitle = "Open links from other apps in Arko."
  public static let steps = ["Open Arko in Settings", "Tap Default Browser App", "Select Arko"]
  public static let action = "Open Arko in Settings"
  public static let later = "Maybe Later"

  public static func numbered(_ steps: [String] = steps) -> [String] {
    steps.enumerated().map { index, step in "\(index + 1). \(step)" }
  }
}
