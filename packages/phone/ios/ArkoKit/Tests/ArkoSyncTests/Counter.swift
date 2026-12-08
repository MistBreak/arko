import ArkoPasswords
import ArkoShared
import ArkoSyncCore
import Foundation
import JavaScriptCore
import Testing
@testable import ArkoSync

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var value: Int { lock.withLock { count } }

  func next() -> Int {
    lock.withLock {
      defer { count += 1 }
      return count
    }
  }
}
