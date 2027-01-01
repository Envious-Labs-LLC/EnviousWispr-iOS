import EnviousWisprCore
import SwiftUI

/// Milestone card shown once on Home after the person has built a real dictation habit.
struct StarPartyCardView: View {
  let words: Int
  let onStar: () -> Void
  let onNoThanks: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.openURL) private var openURL
  @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 36
  @State private var displayedWords: Double = 0
  @State private var didAct = false

  private var pagesLine: String? { StarPartyLedger.pagesLine(words: words) }

  private var headlineAccessibilityLabel: String {
    let wordsText = String(localized: "\(words.formatted()) words by voice!")
    return [wordsText, pagesLine].compactMap(\.self).joined(separator: " ")
  }

  var body: some View {
    Card(spacing: 12) {
      VStack(spacing: 4) {
        GlowingLips(mood: reduceMotion ? .still : .calm)
          .frame(height: 52)
          .padding(.bottom, 2)

        CountingWordNumber(
          value: reduceMotion ? Double(words) : displayedWords, size: numberSize)

        Text("words by voice!")
          .font(.headline(20, like: .title3))
          .foregroundStyle(Color(Palette.text))
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)

        if let pagesLine {
          Text(pagesLine)
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
        }
      }
      .frame(maxWidth: .infinity)
      .accessibilityElement(children: .ignore)
      .accessibilityAddTraits(.isStaticText)
      .accessibilityLabel(headlineAccessibilityLabel)

      Color(Palette.line).frame(height: 1)

      Text("Enjoying it? A star helps others find us.")
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)

      VStack(spacing: 4) {
        Button {
          guard !didAct else { return }
          didAct = true
          onStar()
          openURL(StarPartyLedger.gitHubURL)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "star.fill")
              .foregroundStyle(Color(Palette.colour(0xFFD700)))
              .accessibilityHidden(true)
            Text("Star on GitHub")
          }
        }
        .buttonStyle(.main)
        .accessibilityIdentifier("star on github")

        Button {
          guard !didAct else { return }
          didAct = true
          onNoThanks()
        } label: {
          Text("No thanks")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.accent))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("star card no thanks")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("star card")
    .onAppear {
      if reduceMotion {
        displayedWords = Double(words)
      } else {
        withAnimation(.easeOut(duration: 0.95)) {
          displayedWords = Double(words)
        }
      }
    }
    .onChange(of: words) { _, newWords in
      if reduceMotion {
        displayedWords = Double(newWords)
      } else {
        withAnimation(.easeOut(duration: 0.45)) {
          displayedWords = Double(newWords)
        }
      }
    }
    .onChange(of: reduceMotion) { _, isReduced in
      if isReduced {
        displayedWords = Double(words)
      }
    }
  }
}

private struct CountingWordNumber: View, @MainActor Animatable {
  var value: Double
  var size: CGFloat

  var animatableData: Double {
    get { value }
    set { value = newValue }
  }

  var body: some View {
    Text(Int(value.rounded()).formatted())
      .font(.custom("PlusJakartaSans-Bold", size: size))
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .contentTransition(.identity)
      .foregroundStyle(Color(Palette.accent))
  }
}

#Preview {
  ZStack {
    Wall()
    StarPartyCardView(words: 1240, onStar: {}, onNoThanks: {})
      .padding(16)
  }
}
