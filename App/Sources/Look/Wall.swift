import SwiftUI

/// Behind every page of the app: the sunrise of our Mac app and website by day, night by night.
struct Wall: View {
  @Environment(\.colorScheme) private var look
  @Environment(\.accessibilityReduceTransparency) private var isPlain

  var body: some View {
    Color(Palette.background)
      .overlay {
        if look == .light, !isPlain, let picture = Self.picture {
          Image(uiImage: picture).resizable().scaledToFill()
        }
      }
      .clipped()
      .ignoresSafeArea()
      .accessibilityHidden(true)
  }

  private static let picture = Bundle.main.path(forResource: "sunlit-page", ofType: "jpg")
    .flatMap(UIImage.init(contentsOfFile:))
}

extension Font {
  /// Our own letters, for headlines only. They grow with the text size like the style given.
  static func headline(_ size: CGFloat, like style: Font.TextStyle) -> Font {
    .custom("PlusJakartaSans-Bold", size: size, relativeTo: style)
  }

  /// The words of a dictation: a sentence large, a page of text at reading size. In the largest
  /// text every word has to fit on a line.
  static func dictation(_ words: String, in textSize: DynamicTypeSize) -> Font {
    if textSize.isAccessibilitySize { return words.count > 240 ? .body : .body.bold() }
    return words.count > 240
      ? .body : words.count > 90 ? .headline(23, like: .title2) : .headline(31, like: .largeTitle)
  }
}
