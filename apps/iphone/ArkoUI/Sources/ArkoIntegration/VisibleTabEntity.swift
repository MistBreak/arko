import AppIntents
import ArkoShell
import SwiftUI

public struct VisibleTabEntity: ViewModifier {
  let model: AppModel

  public init(model: AppModel) {
    self.model = model
  }

  public func body(content: Content) -> some View {
    content.appEntityIdentifier(SystemIntegration.visibleTab(in: model))
  }
}
