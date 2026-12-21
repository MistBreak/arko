import AppIntents
import Foundation

public struct OpenURLInArkoIntent: AppIntent {
  public static let title: LocalizedStringResource = "Open in Arko"
  public static let description = IntentDescription("Opens a web page in a new tab in Arko.")
  public static let supportedModes: IntentModes = .foreground
  public static let isDiscoverable = false

  @Parameter(title: "URL")
  public var url: URL

  public static var parameterSummary: some ParameterSummary {
    Summary("Open \(\.$url) in Arko")
  }

  public init() {}

  @MainActor
  public func perform() async throws -> some IntentResult {
    let clean = try IntentInput.webURL(url)
    SystemLinkCenter.shared.deliver(.open(url: clean))
    return .result()
  }
}
