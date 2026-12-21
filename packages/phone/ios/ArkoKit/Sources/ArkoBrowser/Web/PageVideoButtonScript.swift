import ArkoShared
import Foundation

public enum PageVideoButtonScript {
  public static let source: String = {
    guard let url = SharedResources.bundle.url(forResource: "arko-video-button", withExtension: "js", subdirectory: "Scripts/PageMedia"),
          let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
    return text.replacingOccurrences(of: "__ARKO_NATIVE_FLOAT__", with: "false")
  }()
}
