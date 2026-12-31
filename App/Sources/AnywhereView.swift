import SwiftUI

/// How to dictate from any app without the keyboard's microphone, until it has worked.
struct AnywhereView: View {
  enum Way: Hashable { case actionButton, controlCenter, widget }

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reducesMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var isSpoken
  @State private var way = UIDevice.hasActionButton ? Way.actionButton : .controlCenter
  @State private var step = 0
  @State private var isPlaying = true
  /// It has worked, and somebody still turned to that way.
  @State private var wantsSteps = false
  private let dictation = AppDictation.shared

  var body: some View {
    ScrollView {
      VStack(spacing: 18) {
        Picker("How", selection: $way) {
          if UIDevice.hasActionButton { Text("Action button").tag(Way.actionButton) }
          Text("Control Center").tag(Way.controlCenter)
          Text("Widget").tag(Way.widget)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        // Once it has worked, nobody needs the steps.
        if hasWorked, !wantsSteps {
          worked
          // Somebody who listens, or has no use for a film, gets the steps as a list.
        } else if textSize.isAccessibilitySize || reducesMotion || isSpoken {
          Card { StepList(way.steps) }
        } else {
          film
        }
      }
      .frame(maxWidth: .infinity)
      .padding(16)
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Dictate from anywhere")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: way) {
      step = 0
      isPlaying = true
      wantsSteps = hasWorked
    }
    .onChange(of: dictation.page, initial: true) { _, page in
      if hasWorked, case .words = page { wantsSteps = false }
    }
    .task(id: way) { await play() }
    // Not while the dictation lies over this page: it has its own words to say.
    .announcing(
      hasWorked && !wantsSteps && dictation.page == .closed
        ? String(localized: "It works.") : nil)
  }

  private var hasWorked: Bool {
    dictation.workedFrom.contains(way == .widget ? .widget : .outside)
  }

  /// The person's own sentence is in the bar at the bottom.
  private var worked: some View {
    VStack(spacing: 14) {
      Image(systemName: "checkmark.circle.fill")
        .font(.system(size: 64))
        .foregroundStyle(Color(Palette.button))
        .accessibilityHidden(true)
      Text("It works").font(.headline(30, like: .title))
    }
    .multilineTextAlignment(.center)
    .padding(.top, 60)
  }

  private var film: some View {
    VStack(spacing: 22) {
      PhoneDrawing(way: way, step: step)
        .id(way)
        .contentShape(.rect)
        .onTapGesture { turn(to: (step + 1) % way.steps.count) }
        .gesture(
          DragGesture(minimumDistance: 24).onEnded { drag in
            let next = step + (drag.translation.width < 0 ? 1 : -1)
            if way.steps.indices.contains(next) { turn(to: next) }
          })
      Text(way.steps[step])
        .font(.title3.weight(.semibold))
        .multilineTextAlignment(.center)
        .id(step)
        .transition(.opacity)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .top)
      HStack(spacing: 0) {
        ForEach(way.steps.indices, id: \.self) { index in
          Button {
            turn(to: index)
          } label: {
            Capsule()
              .fill(Color(index == step ? Palette.button : Palette.line))
              .frame(width: 28, height: 6)
              .frame(width: 44, height: 44)
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Step \(index + 1) of \(way.steps.count)")
        }
      }
    }
    .padding(.top, 10)
  }

  private func turn(to index: Int) {
    isPlaying = false
    withAnimation(.snappy) { step = index }
  }

  /// Once through, then it waits at the step that asks to try it.
  private func play() async {
    while isPlaying, step < way.steps.count - 1 {
      do { try await Task.sleep(for: .seconds(2.6)) } catch { return }
      if isPlaying { withAnimation(.snappy) { step += 1 } }
    }
  }
}

extension AnywhereView.Way {
  @MainActor var steps: [LocalizedStringKey] {
    switch self {
    case .actionButton:
      [
        "In Settings, tap Action Button", "Swipe to Controls", "Pick Dictate",
        "Now hold the button",
      ]
    case .controlCenter:
      [
        UIDevice.hasHomeButton
          ? "Swipe up from the bottom" : "Swipe down from the top right",
        "Tap +, then Add a Control", "Pick Dictate", "Now tap it",
      ]
    case .widget:
      [
        "Hold an empty spot on your Home Screen", "Tap Edit, then Add Widget",
        "Pick EnviousWispr, then Add Widget", "Now tap Record",
      ]
    }
  }
}

/// Numbered, one under the other.
private struct StepList: View {
  @Environment(\.dynamicTypeSize) private var textSize
  let steps: [LocalizedStringKey]

  init(_ steps: [LocalizedStringKey]) { self.steps = steps }

  var body: some View {
    // In the largest text each number goes above its step, which then has the whole width.
    let row =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    VStack(alignment: .leading, spacing: 14) {
      ForEach(steps.indices, id: \.self) { index in
        row {
          // Digits of one width, so that every step starts at the same place.
          Text(verbatim: "\(index + 1)")
            .font(.subheadline.bold().monospacedDigit())
            .foregroundStyle(Color(Palette.accent))
          Text(steps[index])
        }
        .accessibilityElement(children: .combine)
      }
    }
    // One size short of the largest, where a small iPhone would break "EnviousWispr".
    .dynamicTypeSize(...DynamicTypeSize.accessibility4)
  }
}

/// A small iPhone that shows what the step's one line says.
private struct PhoneDrawing: View {
  let way: AnywhereView.Way
  let step: Int

  /// A small iPhone has no room for more.
  private var scale: CGFloat { UIDevice.hasHomeButton ? 0.88 : 1.2 }
  private static let glass = Color(Palette.colour(0x15101F))
  private static let part = Color(Palette.colour(0x2F2840))
  private static let lit = Color(Palette.colour(0x7C3AED))

  var body: some View {
    let isTrying = step == 3
    HStack(alignment: .top, spacing: -2) {
      Capsule()
        .fill(way == .actionButton && isTrying ? Self.lit : Self.part)
        .frame(width: 9, height: 40)
        .phaseAnimator([1, 1.35], trigger: step) { button, size in
          button.scaleEffect(way == .actionButton && isTrying ? size : 1, anchor: .trailing)
        } animation: { _ in
          .easeInOut(duration: 0.5)
        }
        .padding(.top, 78)
        .opacity(UIDevice.hasActionButton ? 1 : 0)
      screen
        .padding(.horizontal, 14)
        .padding(.top, 42)
        .frame(width: 196, height: 330, alignment: .top)
        .background(Self.glass, in: .rect(cornerRadius: 36, style: .continuous))
        .overlay(alignment: .top) {
          island(isOpen: isTrying).padding(.top, 11)
        }
        .overlay {
          RoundedRectangle(cornerRadius: 36, style: .continuous)
            .strokeBorder(Self.part, lineWidth: 3)
        }
    }
    .padding(.trailing, 7)
    .foregroundStyle(.white)
    .dynamicTypeSize(.large)
    .scaleEffect(scale)
    .frame(width: 210 * scale, height: 330 * scale)
    .accessibilityHidden(true)
  }

  private func island(isOpen: Bool) -> some View {
    HStack {
      if isOpen {
        Lips(mood: .listening) { 0.6 }.frame(width: 26)
        Spacer()
        Text("Listening").font(.caption.weight(.semibold))
      }
    }
    .padding(.horizontal, 12)
    .frame(width: isOpen ? 150 : 58, height: isOpen ? 34 : 18)
    .background(.black, in: .capsule)
  }

  @ViewBuilder private var screen: some View {
    switch (way, step) {
    case (.actionButton, 0): rows(lit: "Action Button", symbol: "button.horizontal.top.press")
    case (.actionButton, 1): controlsPage
    case (.controlCenter, 0): controls(isAdding: false).overlay { swipe }
    case (.controlCenter, 1): controls(isAdding: true)
    case (.widget, 0): homeScreen { hold }
    case (.widget, 1): homeScreen { editing }
    case (.widget, 2): rows(lit: "EnviousWispr", symbol: "mic.fill")
    case (.widget, _): homeScreen { widget }
    case (_, 2): rows(lit: "Dictate", symbol: "mic.fill")
    case (.controlCenter, _):
      Image(systemName: "mic.fill")
        .font(.system(size: 34, weight: .semibold))
        .foregroundStyle(Self.glass)
        .frame(width: 92, height: 92)
        .background(.white, in: .circle)
        .padding(.top, 70)
    default:
      VStack(alignment: .leading, spacing: 10) {
        RoundedRectangle(cornerRadius: 14).fill(Self.part).frame(width: 120, height: 34)
        RoundedRectangle(cornerRadius: 14).fill(Self.part).frame(width: 92, height: 34)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 34)
    }
  }

  /// A list with the one row to tap picked out.
  private func rows(lit name: LocalizedStringKey, symbol: String) -> some View {
    VStack(spacing: 8) {
      ForEach(0..<5, id: \.self) { index in
        HStack(spacing: 8) {
          if index == 2 {
            Image(systemName: symbol).font(.footnote)
            Text(name).font(.footnote.weight(.semibold))
          } else {
            Capsule().fill(.white.opacity(0.22)).frame(
              width: [84, 104, 0, 70, 92][index], height: 7)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(index == 2 ? Self.lit : Self.part, in: .rect(cornerRadius: 12))
      }
    }
    .padding(.top, 8)
  }

  /// The Action button's own page, swiped to Controls.
  private var controlsPage: some View {
    VStack(spacing: 18) {
      HStack(spacing: 12) {
        ForEach(["moon.fill", "camera.fill", "switch.2", "flashlight.on.fill"], id: \.self) {
          name in
          let isIt = name == "switch.2"
          Image(systemName: name)
            .font(.system(size: isIt ? 24 : 13, weight: .semibold))
            .frame(width: isIt ? 60 : 30, height: isIt ? 60 : 30)
            .background(isIt ? Self.lit : Self.part, in: .circle)
        }
      }
      .padding(.top, 62)
      Text("Controls").font(.headline)
      Text("Choose a Control")
        .font(.footnote.weight(.semibold))
        .frame(maxWidth: .infinity, minHeight: 38)
        .background(Self.lit, in: .capsule)
    }
  }

  private func controls(isAdding: Bool) -> some View {
    VStack(spacing: 14) {
      if isAdding {
        HStack {
          Image(systemName: "plus").font(.headline)
            .frame(width: 34, height: 34).background(Self.lit, in: .circle)
          Spacer()
        }
      }
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10
      ) {
        ForEach(
          ["airplane", "wifi", "flashlight.off.fill", "camera.fill", "timer", "moon.fill"],
          id: \.self
        ) { name in
          Image(systemName: name).font(.system(size: 17))
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Self.part, in: .capsule)
        }
      }
      if isAdding {
        Label("Add a Control", systemImage: "plus")
          .font(.footnote.weight(.semibold))
          .frame(maxWidth: .infinity, minHeight: 38)
          .background(Self.lit, in: .capsule)
      }
    }
    .padding(.top, isAdding ? 2 : 14)
  }

  /// Apps in rows, and something in the place above them.
  private func homeScreen(@ViewBuilder _ top: () -> some View) -> some View {
    VStack(spacing: 14) {
      top().frame(height: 92)
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12
      ) {
        ForEach(0..<12, id: \.self) { _ in
          RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Self.part)
            .aspectRatio(1, contentMode: .fit)
        }
      }
    }
    .padding(.top, 14)
  }

  private var hold: some View {
    Circle()
      .fill(.white.opacity(0.9))
      .frame(width: 26, height: 26)
      .phaseAnimator([1.0, 2.3]) { finger, size in
        finger.background {
          Circle().fill(Self.lit.opacity(0.55)).scaleEffect(size)
        }
      } animation: { _ in
        .easeInOut(duration: 1)
      }
  }

  private var editing: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Edit")
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(Self.part, in: .capsule)
      Label("Add Widget", systemImage: "widget.small.badge.plus")
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Self.lit, in: .rect(cornerRadius: 14))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var widget: some View {
    HStack(spacing: 0) {
      VStack(spacing: 7) {
        Lips(mood: .still) { 0 }.frame(width: 38)
        Text("Record").font(.caption2.weight(.semibold))
      }
      .frame(width: 64)
      .frame(maxHeight: .infinity)
      .background(.white.opacity(0.12))
      .overlay {
        UnevenRoundedRectangle(
          topLeadingRadius: 18, bottomLeadingRadius: 18, style: .continuous
        )
        .strokeBorder(Self.lit, lineWidth: 2.5)
      }
      // The notes made before.
      VStack(alignment: .leading, spacing: 17) {
        ForEach([66, 84, 52], id: \.self) { width in
          Capsule().fill(.white.opacity(0.22)).frame(width: width, height: 7)
        }
      }
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(.black)
    .clipShape(.rect(cornerRadius: 18, style: .continuous))
  }

  private var swipe: some View {
    Image(systemName: UIDevice.hasHomeButton ? "arrow.up" : "arrow.down")
      .font(.system(size: 46, weight: .bold))
      .foregroundStyle(Color(Palette.colour(0xFFD700)))
      .phaseAnimator([-26.0, 34.0]) { arrow, y in
        arrow.offset(x: 52, y: UIDevice.hasHomeButton ? -y : y)
      } animation: { _ in
        .easeInOut(duration: 1)
      }
  }
}

/// A corner of Control Center with our microphone picked out.
struct ControlCenterDrawing: View {
  @Environment(\.colorScheme) private var colorScheme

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
    // In dark the card behind has nearly the same colour, so the panel has an edge of its own.
    .overlay {
      if colorScheme == .dark {
        RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12))
      }
    }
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
