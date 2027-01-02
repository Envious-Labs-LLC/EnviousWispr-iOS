import EnviousWisprCore
import SwiftUI

/// Reusable target language picker for Dictate & Translate mode.
///
/// Active only when a cloud or self-hosted AI polish provider is active. When EG-1 or Off is
/// selected, the picker stays inert with a single-line disclosure explaining the requirement.
struct TranslationTargetPicker: View {
  @Binding var selection: TranslationTarget?
  var isEnabled: Bool
  var targets: [TranslationTarget] = TranslationTarget.commonTargets
  var disabledNote: LocalizedStringResource =
    "Requires a cloud or self-hosted AI polish provider."

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Menu {
        Button {
          selection = nil
        } label: {
          HStack {
            Text("Same as spoken")
            if selection == nil {
              Image(systemName: "checkmark")
            }
          }
        }
        Divider()
        ForEach(availableTargets) { target in
          Button {
            selection = target
          } label: {
            HStack {
              Text(verbatim: target.displayName)
              if selection?.bcp47 == target.bcp47 {
                Image(systemName: "checkmark")
              }
            }
          }
        }
      } label: {
        ViewThatFits(in: .horizontal) {
          HStack {
            titleLabel
            Spacer()
            valueView
          }
          .lineLimit(1)
          VStack(alignment: .leading, spacing: 4) {
            titleLabel
            valueView
          }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .disabled(!isEnabled)
      .accessibilityIdentifier("translation target picker")
      .accessibilityValue(currentValueString)

      Text(noteText)
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("translation target note")
    }
  }

  private var availableTargets: [TranslationTarget] {
    guard let selection,
      !targets.contains(where: { $0.bcp47 == selection.bcp47 })
    else {
      return targets
    }
    return [selection] + targets
  }

  private var titleLabel: some View {
    Text("Translate to")
      .foregroundStyle(Color(isEnabled ? Palette.text : Palette.secondaryText))
  }

  private var valueView: some View {
    HStack(spacing: 6) {
      (selection.map { Text(verbatim: $0.displayName) } ?? Text("Same as spoken"))
        .foregroundStyle(
          Color(isEnabled && selection != nil ? Palette.accent : Palette.secondaryText))
      Image(systemName: "chevron.up.chevron.down")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color(Palette.secondaryText))
        .accessibilityHidden(true)
    }
  }

  private var currentValueString: String {
    selection?.displayName ?? String(localized: "Same as spoken")
  }

  private var noteText: LocalizedStringResource {
    guard isEnabled else { return disabledNote }
    if let target = selection {
      return "Dictations translate into \(target.displayName)."
    }
    return "Dictations stay in the language you speak."
  }
}

/// Standalone rounded card wrapping `TranslationTargetPicker` for scroll pages using `Wall`.
struct TranslationTargetCard: View {
  @Binding var selection: TranslationTarget?
  var isEnabled: Bool
  var targets: [TranslationTarget] = TranslationTarget.commonTargets

  var body: some View {
    Card(spacing: 8) {
      TranslationTargetPicker(
        selection: $selection,
        isEnabled: isEnabled,
        targets: targets
      )
    }
  }
}

#Preview {
  ScrollView {
    VStack(spacing: 14) {
      TranslationTargetCard(
        selection: .constant(
          TranslationTarget(bcp47: "es", shortName: "Spanish", displayName: "Spanish")),
        isEnabled: true
      )
      TranslationTargetCard(
        selection: .constant(nil),
        isEnabled: false
      )
    }
    .padding(16)
  }
  .background(Wall())
}
