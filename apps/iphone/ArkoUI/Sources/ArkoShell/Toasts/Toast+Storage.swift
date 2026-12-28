import ArkoDesign
import Foundation

extension Toast {
  public static func storageProblem(_ code: StorageCode) -> Toast {
    switch code {
    case .newerSchema:
      Toast(key: "storage-newer", title: "Your tabs were saved by a newer Arko. Update Arko to see them.", tone: .warning, length: .long, outcome: .warning)
    case .protectedDataUnavailable:
      Toast(key: "storage-locked", title: "Unlock your iPhone to load your tabs.", systemImage: "lock.fill", length: .long)
    case .corrupt:
      Toast(key: "storage-corrupt", title: "Arko couldn’t read its saved tabs.", tone: .warning, length: .long, outcome: .warning)
    case .changeDropped:
      Toast(key: "storage-dropped", title: "Arko couldn’t save one of your changes.", tone: .warning, length: .long, outcome: .warning)
    case .busy, .full, .io:
      .unsavedChanges()
    }
  }
}
