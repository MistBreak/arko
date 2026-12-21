import Foundation

enum BuildFlags {
  static var isTestBuild: Bool {
    (Bundle.main.object(forInfoDictionaryKey: "ArkoTestBuild") as? String)?.uppercased() == "YES"
  }

  static var defaultBrowserEntitled: Bool {
    (Bundle.main.object(forInfoDictionaryKey: "ArkoDefaultBrowser") as? String)?.uppercased() == "YES"
  }
}
