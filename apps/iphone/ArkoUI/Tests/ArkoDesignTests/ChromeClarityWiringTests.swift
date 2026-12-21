import Foundation
import Testing

nonisolated struct ChromeClarityWiringTests {
  static let chromeFiles = [
    "ArkoBrowsing/Bar/PageBar.swift",
    "ArkoDeck/Views/DeckBottomBar.swift",
    "ArkoDeck/Views/DeckGlassCircle.swift",
    "ArkoDeck/Views/DeckHeaderRow.swift",
    "ArkoStart/StartBar.swift",
    "ArkoSearch/Stage/SearchStage.swift",
    "ArkoSettings/Views/SettingsRoot.swift",
    "ArkoBrowsing/Overlays/MiniPlayer.swift",
  ]

  static func source(_ path: String) throws -> String {
    let sources = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Sources")
    return try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
  }

  @Test(arguments: chromeFiles)
  func `chrome reads the stored clarity`(path: String) throws {
    let text = try Self.source(path)
    #expect(text.contains("@Environment(\\.glassClarity)"))
    #expect(!text.contains("GlassTokens.glass(interactive:"))
    #expect(!text.contains(".glassEffect("))
  }
}
