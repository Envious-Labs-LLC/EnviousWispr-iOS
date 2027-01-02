import SwiftUI

/// Display-only live transcript preview shown above the dictation bar while listening.
/// Never alters final transcription output and stays hidden from VoiceOver while the mic is open.
struct LivePreviewCaption: View {
  let words: String

  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
  @Environment(\.colorSchemeContrast) private var contrast
  private static let tailID = "live-preview-tail"

  static func normalized(_ words: String) -> String {
    words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private var displayText: String {
    Self.normalized(words)
  }

  var body: some View {
    if !displayText.isEmpty {
      // Sized by a 3-line-capped hidden Text so growing speech never pushes DictationBar buttons,
      // while the inner ScrollView anchors to the tail to keep the latest spoken words visible.
      Text(verbatim: displayText)
        .font(.subheadline)
        .lineLimit(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hidden()
        .overlay {
          ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
              Text(verbatim: displayText)
                .font(.subheadline)
                .foregroundStyle(Color(Palette.text))
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(Self.tailID)
            }
            .defaultScrollAnchor(.bottom)
            .allowsHitTesting(false)
            .onAppear {
              proxy.scrollTo(Self.tailID, anchor: .bottom)
            }
            .onChange(of: displayText) { _, _ in
              if reducesMotion {
                proxy.scrollTo(Self.tailID, anchor: .bottom)
              } else {
                withAnimation(.easeOut(duration: 0.12)) {
                  proxy.scrollTo(Self.tailID, anchor: .bottom)
                }
              }
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(Palette.field), in: RoundedRectangle.card)
        .overlay {
          if contrast == .increased {
            RoundedRectangle.card.strokeBorder(Color(Palette.secondaryText))
          }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Text(verbatim: displayText))
        .accessibilityIdentifier("live preview caption")
        .accessibilityHidden(voiceOverEnabled)
    }
  }
}
