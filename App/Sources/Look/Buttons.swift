import SwiftUI

/// The one thing to do on a page: filled, white words. A page has one.
struct MainButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .wideButton()
      .foregroundStyle(Color(Palette.onButton))
      .background(Color(Palette.button), in: .capsule)
      .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
  }
}

/// Whatever else can be done there.
struct SecondButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .wideButton()
      .foregroundStyle(Color(Palette.text))
      .opacity(isEnabled ? 1 : 0.5)
      .glassEffect(.regular.interactive(), in: .capsule)
      .contentShape(.capsule)
  }
}

extension ButtonStyle where Self == MainButtonStyle {
  static var main: MainButtonStyle { MainButtonStyle() }
}

extension ButtonStyle where Self == SecondButtonStyle {
  static var second: SecondButtonStyle { SecondButtonStyle() }
}

extension View {
  /// One line, so that the largest text never breaks a word.
  fileprivate func wideButton() -> some View {
    font(.headline)
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, minHeight: 54)
  }
}

/// Two buttons side by side with the main one on the right, or on top in the largest text. Not on
/// an iPhone held sideways, which has no height to spare: there their text stops growing earlier.
struct ButtonPair<Second: View, Main: View>: View {
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.verticalSizeClass) private var height
  @ViewBuilder let second: Second
  @ViewBuilder let main: Main

  var body: some View {
    if textSize.isAccessibilitySize, height != .compact {
      VStack(spacing: 10) {
        main
        second
      }
    } else {
      HStack(spacing: 12) {
        second
        main
      }
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
  }
}
