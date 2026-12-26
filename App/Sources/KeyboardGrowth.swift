import SwiftUI

extension View {
  /// A keyboard comes up in steps, and iOS follows only the first. On the scroll view itself, this
  /// calls `action` each time the keyboard covers more of it, so the field can be brought back.
  func onKeyboardGrowth(perform action: @escaping () -> Void) -> some View {
    onScrollGeometryChange(for: CGFloat.self) {
      $0.contentInsets.bottom
    } action: { before, now in
      // Not while a finger drags the keyboard away.
      if now > before { action() }
    }
  }
}
