import AppIntents
import Foundation

public nonisolated enum IntentFailure: Error, Hashable, CustomLocalizedStringResourceConvertible {
  case notWebPage
  case tabGone
  case bookmarkGone
  case noPage
  case privatePage
  case pageNotLoaded
  case summaryUnavailable(String)
  case needsSync
  case bookmarkNotSaved
  case spaceGone
  case historyNotCleared
  case emptyPhrase

  public var localizedStringResource: LocalizedStringResource {
    switch self {
    case .notWebPage: "Arko opens web pages that start with http or https."
    case .tabGone: "That tab isn’t open anymore."
    case .bookmarkGone: "That bookmark isn’t available anymore."
    case .noPage: "There’s no page open in Arko."
    case .privatePage: "Incognito pages stay out of Siri and Shortcuts."
    case .pageNotLoaded: "Open the tab in Arko, then try again."
    case .summaryUnavailable(let message): "\(message)"
    case .needsSync: "Sync with your computer to add bookmarks."
    case .bookmarkNotSaved: "Arko couldn’t save that bookmark. Try again."
    case .spaceGone: "That Space isn’t on this iPhone anymore."
    case .historyNotCleared: "Arko couldn’t clear your history. Try again."
    case .emptyPhrase: "Say or type what to find."
    }
  }
}
