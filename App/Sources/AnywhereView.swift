import SwiftUI

/// How to dictate from any app without the keyboard's microphone, and that it works once it has.
struct AnywhereView: View {
  @Environment(\.dynamicTypeSize) private var textSize
  private let dictation = AppDictation.shared

  var body: some View {
    ScrollViewReader { page in
      ScrollView {
        VStack(spacing: 14) {
          if dictation.hasWorkedFromOutside { worked }
          Text(
            "Start talking in the app you are in. With our keyboard open, your words are typed at the end of your text. If the cursor is elsewhere, or you type or close the keyboard meanwhile, they wait behind Insert, and on the clipboard."
          )
          .foregroundStyle(Color(Palette.secondaryText))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 18)
          if UIDevice.hasActionButton { actionButton }
          controlCenter
        }
        .padding(16)
        .id(Place.top)
      }
      // The news is at the top, and the person may come back to the bottom of the page.
      .onChange(of: dictation.hasWorkedFromOutside) { page.scrollTo(Place.top, anchor: .top) }
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Dictate from anywhere")
    .navigationBarTitleDisplayMode(.inline)
    // Not while the dictation lies over this page: it has its own words to say.
    .announcing(
      dictation.hasWorkedFromOutside && dictation.page == .closed
        ? String(localized: "It works. You can do that in any app.") : nil)
  }

  private enum Place { case top }

  private var worked: some View {
    Card {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
        Text("It works. You can do that in any app.")
      }
      .font(.headline)
      .foregroundStyle(Color(Palette.accent))
    }
  }

  private var actionButton: some View {
    Card {
      if !textSize.isAccessibilitySize { ActionButtonDrawing() }
      heading("Action button")
      Text("The quickest way: one press, and the app you are in stays as it is.")
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
      Steps([
        "In Settings, tap Action Button.", "Swipe to Controls and tap the menu under it.",
        "Choose Dictate from EnviousWispr.",
      ])
      tryIt
    }
  }

  private var controlCenter: some View {
    Card {
      if !textSize.isAccessibilitySize { ControlCenterDrawing() }
      heading("Control Center")
      Steps([
        UIDevice.hasHomeButton
          ? "Swipe up from the bottom of the screen." : "Swipe down from the top right corner.",
        "Tap the plus, then Add a Control.", "Find EnviousWispr and tap Dictate.",
      ])
      tryIt
    }
  }

  private func heading(_ title: LocalizedStringKey) -> some View {
    Text(title)
      .font(.headline)
      .padding(.top, textSize.isAccessibilitySize ? 0 : 6)
      .accessibilityAddTraits(.isHeader)
  }

  @ViewBuilder private var tryIt: some View {
    if !dictation.hasWorkedFromOutside {
      Text("Press it now to try it.")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color(Palette.accent))
        .padding(.top, 4)
    }
  }
}

/// Numbered, one under the other.
private struct Steps: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let steps: [LocalizedStringKey]

  init(_ steps: [LocalizedStringKey]) { self.steps = steps }

  var body: some View {
    // In the largest text each number goes above its step, which then has the whole width.
    let row =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    VStack(alignment: .leading, spacing: 12) {
      ForEach(steps.indices, id: \.self) { index in
        row {
          Text(verbatim: "\(index + 1)")
            .font(.subheadline.bold())
            .foregroundStyle(Color(Palette.accent))
          Text(steps[index])
        }
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.top, 4)
    // One size short of the largest, where a small iPhone would break "EnviousWispr".
    .dynamicTypeSize(...DynamicTypeSize.accessibility4)
  }
}

/// The top of an iPhone, with the button at its side.
private struct ActionButtonDrawing: View {
  var body: some View {
    HStack(alignment: .bottom, spacing: 0) {
      Capsule()
        .fill(Color(Palette.button))
        .frame(width: 7, height: 30)
        .padding(.bottom, 42)
      UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26)
        .fill(Color(Palette.colour(0x0F0A1A)))
        .frame(width: 128, height: 88)
        .overlay(alignment: .top) {
          Capsule()
            .fill(Color(Palette.colour(0x2B2539)))
            .frame(width: 40, height: 11)
            .padding(.top, 10)
        }
        .overlay { Lips().frame(width: 46).padding(.top, 16) }
    }
    .frame(maxWidth: .infinity, minHeight: 100, alignment: .bottom)
    .background(Color(Palette.tint), in: .rect(cornerRadius: 18, style: .continuous))
    .clipShape(.rect(cornerRadius: 18, style: .continuous))
    .accessibilityHidden(true)
  }
}

/// A corner of Control Center with our microphone picked out.
private struct ControlCenterDrawing: View {
  var body: some View {
    HStack(spacing: 14) {
      other("airplane")
      other("flashlight.off.fill")
      Image(systemName: "mic.fill")
        .foregroundStyle(Color(Palette.colour(0x0F0A1A)))
        .frame(width: 50, height: 50)
        .background(.white, in: .circle)
        .padding(5)
        .overlay(Circle().strokeBorder(Color(Palette.colour(0xA78BFA)), lineWidth: 2.5))
      other("camera.fill")
    }
    .font(.system(size: 20))
    .frame(maxWidth: .infinity, minHeight: 100)
    .background(
      LinearGradient(
        colors: [Color(Palette.colour(0x3B3350)), Color(Palette.colour(0x1C1828))],
        startPoint: .top, endPoint: .bottom),
      in: .rect(cornerRadius: 18, style: .continuous)
    )
    .accessibilityHidden(true)
  }

  private func other(_ symbol: String) -> some View {
    Image(systemName: symbol)
      .foregroundStyle(.white.opacity(0.55))
      .frame(width: 50, height: 50)
      .background(.white.opacity(0.12), in: .circle)
  }
}

#Preview { NavigationStack { AnywhereView() } }
