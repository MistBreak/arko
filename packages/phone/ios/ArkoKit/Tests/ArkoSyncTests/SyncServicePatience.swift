import Foundation
@testable import ArkoSync

extension SyncService {
  @discardableResult
  func withoutWallClockDeadline() -> SyncService {
    transitionDeadlineElapsed = { try? await Task.sleep(for: .seconds(86_400)) }
    return self
  }
}
