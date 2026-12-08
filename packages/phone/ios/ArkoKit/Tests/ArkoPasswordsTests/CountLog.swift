import CryptoKit
import Foundation
import JavaScriptCore
@testable import ArkoPasswords

final class CountLog: @unchecked Sendable {
  private let lock = NSLock()
  private var seen: [MirrorCount] = []
  var counts: [MirrorCount] { lock.withLock { seen } }
  func note(_ count: MirrorCount) { lock.withLock { seen.append(count) } }
}
