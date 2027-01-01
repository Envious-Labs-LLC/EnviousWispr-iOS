import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Standalone suggestion chips and opt-in AI alias trigger for `WordView`.
/// Shows instant offline CamelCase and initialism splits as the word is typed, and runs a
/// single-word BYOK cloud lookup only when the user explicitly taps "Suggest aliases".
struct WordAliasSuggestionsRow: View {
  let word: String
  @Binding var heardAs: String
  let usesNewlineAliases: Bool
  var existingDictionaryWords: Set<String> = []

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var aiOption: AIOption?
  @State private var aiSuggestions: [String] = []
  @State private var aiTargetWord = ""
  @State private var isLoadingAI = false
  @State private var refreshToken = 0
  @State private var aiTask: Task<Void, Never>?

  private struct AIOption: Equatable {
    let provider: CloudPolishProvider
    let model: CloudPolishModel
  }

  private var trimmedWord: String {
    word.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var existingAliases: [String] {
    CustomWordsTransfer.parseEditedAliases(
      heardAs,
      usesNewlineSeparation: usesNewlineAliases
    )
    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    .filter { !$0.isEmpty }
  }

  private var excludingSet: Set<String> {
    var set = existingDictionaryWords
    set.formUnion(existingAliases)
    return set
  }

  private var displayedSuggestions: [String] {
    guard !trimmedWord.isEmpty else { return [] }
    let offline = AliasSuggester.suggestOffline(for: trimmedWord, excluding: excludingSet)
    let activeAI: [String] =
      aiTargetWord.caseInsensitiveCompare(trimmedWord) == .orderedSame ? aiSuggestions : []

    var combined: [String] = []
    var seen: Set<String> = []
    let excludedLower = Set(excludingSet.map { $0.lowercased() })

    for candidate in offline + activeAI {
      let lower = candidate.lowercased()
      guard candidate.caseInsensitiveCompare(trimmedWord) != .orderedSame,
        !excludedLower.contains(lower),
        seen.insert(lower).inserted
      else { continue }
      combined.append(candidate)
      if combined.count >= AliasSuggester.maximumSuggestions { break }
    }
    return combined
  }

  var body: some View {
    Group {
      if !displayedSuggestions.isEmpty || (aiOption != nil && !trimmedWord.isEmpty) {
        VStack(alignment: .leading, spacing: 10) {
          if !displayedSuggestions.isEmpty {
            Text("Suggestions")
              .font(.footnote.weight(.medium))
              .quiet()

            WrappingChipsLayout(spacing: 8) {
              ForEach(displayedSuggestions, id: \.self) { suggestion in
                Button {
                  appendSuggestion(suggestion)
                } label: {
                  HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "plus")
                      .font(.caption.weight(.semibold))
                    Text(verbatim: suggestion)
                      .font(.subheadline.weight(.medium))
                      .lineLimit(textSize.isAccessibilitySize ? nil : 1)
                      .multilineTextAlignment(.leading)
                      .fixedSize(horizontal: false, vertical: true)
                  }
                  .foregroundStyle(Color(Palette.accent))
                  .padding(.horizontal, 12)
                  .padding(.vertical, 8)
                  .frame(minHeight: 44)
                  .background(
                    Color(Palette.tint),
                    in: .rect(cornerRadius: 22, style: .continuous)
                  )
                  .contentShape(.rect(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add \(suggestion)")
                .accessibilityHint("Adds \(suggestion) to Heard as")
                .accessibilityIdentifier("alias suggestion \(suggestion)")
              }
            }
          }

          if let aiOption, !trimmedWord.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
              Button {
                requestAISuggestions(with: aiOption)
              } label: {
                HStack(spacing: 8) {
                  if isLoadingAI {
                    ProgressView()
                      .controlSize(.small)
                  } else {
                    Image(systemName: "sparkles")
                  }
                  Text("Suggest aliases")
                    .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color(Palette.accent))
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(.rect)
              }
              .buttonStyle(.borderless)
              .disabled(isLoadingAI)
              .accessibilityIdentifier("suggest aliases")

              Text("Tapping AI suggestions sends this word to \(aiOption.provider.name).")
                .font(.footnote)
                .quiet()
            }
          }
        }
        .padding(.vertical, 2)
      } else {
        // Zero-height placeholder so `.task` stays active inside a Form without showing an empty row.
        Color.clear.frame(height: 0)
          .listRowInsets(EdgeInsets())
          .listRowSeparator(.hidden)
          .listRowBackground(Color.clear)
          .accessibilityHidden(true)
      }
    }
    .task(id: refreshToken) {
      await refreshAIAvailability()
    }
    .task {
      let changes = NotificationCenter.default.notifications(
        named: PolishSetup.didChangeNotification
      )
      for await _ in changes {
        refreshToken += 1
      }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        refreshToken += 1
      }
    }
    .onChange(of: trimmedWord) {
      aiTask?.cancel()
      aiTask = nil
      isLoadingAI = false
      if aiTargetWord.caseInsensitiveCompare(trimmedWord) != .orderedSame {
        aiSuggestions = []
        aiTargetWord = ""
      }
    }
    .onDisappear {
      aiTask?.cancel()
      aiTask = nil
      isLoadingAI = false
    }
  }

  private func appendSuggestion(_ suggestion: String) {
    var current = existingAliases
    guard !current.contains(where: { $0.caseInsensitiveCompare(suggestion) == .orderedSame }) else {
      return
    }
    current.append(suggestion)
    let separator = usesNewlineAliases ? "\n" : ", "
    heardAs = current.joined(separator: separator)
  }

  private func refreshAIAvailability() async {
    let settings = PolishSettings(appGroup: appGroup)
    guard settings?.onDevice != .on,
      let provider = settings?.provider,
      settings?.isAllowed(provider) == true
    else {
      if !Task.isCancelled {
        aiOption = nil
      }
      return
    }

    let keys = PolishKeys(appGroup: appGroup)
    let presence = await keys.presence(for: provider)
    guard !Task.isCancelled else { return }
    guard presence == .present else {
      aiOption = nil
      return
    }

    let model =
      settings?.model(for: provider)
      ?? CloudPolishModel.choices(for: provider).first(where: \.isRecommended)
      ?? CloudPolishModel.choices(for: provider).first
    aiOption = model.map { AIOption(provider: provider, model: $0) }
  }

  private func requestAISuggestions(with option: AIOption) {
    let requestedWord = trimmedWord
    guard !requestedWord.isEmpty, !isLoadingAI else { return }
    let exclusions = excludingSet

    aiTask?.cancel()
    isLoadingAI = true
    aiTask = Task {
      let suggestions = await AliasSuggester.suggestWithAI(
        for: requestedWord,
        excluding: exclusions,
        provider: option.provider,
        model: option.model,
        accessGroup: appGroup
      )
      guard !Task.isCancelled,
        trimmedWord.caseInsensitiveCompare(requestedWord) == .orderedSame
      else { return }
      aiTargetWord = requestedWord
      aiSuggestions = suggestions
      isLoadingAI = false
    }
  }
}

/// Flow-wraps suggestion chips across rows at any width and Dynamic Type size.
private struct WrappingChipsLayout: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(
    proposal: ProposedViewSize,
    subviews: Subviews,
    cache: inout ()
  ) -> CGSize {
    let maxWidth = proposal.width ?? .greatestFiniteMagnitude
    let arrangement = arrange(subviews: subviews, maxWidth: maxWidth)
    return arrangement.size
  }

  func placeSubviews(
    in bounds: CGRect,
    proposal: ProposedViewSize,
    subviews: Subviews,
    cache: inout ()
  ) {
    let arrangement = arrange(subviews: subviews, maxWidth: bounds.width)
    for (index, subview) in subviews.enumerated() where index < arrangement.origins.count {
      let origin = arrangement.origins[index]
      subview.place(
        at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
        proposal: ProposedViewSize(
          width: min(subview.sizeThatFits(.unspecified).width, bounds.width),
          height: nil
        )
      )
    }
  }

  private func arrange(
    subviews: Subviews,
    maxWidth: CGFloat
  ) -> (origins: [CGPoint], size: CGSize) {
    var origins: [CGPoint] = []
    var currentX: CGFloat = 0
    var currentY: CGFloat = 0
    var rowHeight: CGFloat = 0
    var usedWidth: CGFloat = 0

    for subview in subviews {
      let ideal = subview.sizeThatFits(.unspecified)
      let itemWidth = maxWidth.isFinite ? min(ideal.width, maxWidth) : ideal.width
      let itemSize = subview.sizeThatFits(ProposedViewSize(width: itemWidth, height: nil))

      if currentX > 0, currentX + itemSize.width > maxWidth {
        currentX = 0
        currentY += rowHeight + spacing
        rowHeight = 0
      }

      origins.append(CGPoint(x: currentX, y: currentY))
      currentX += itemSize.width + spacing
      rowHeight = max(rowHeight, itemSize.height)
      usedWidth = max(usedWidth, currentX - spacing)
    }

    let totalHeight = subviews.isEmpty ? 0 : currentY + rowHeight
    let finalWidth = maxWidth.isFinite ? max(usedWidth, maxWidth) : usedWidth
    return (origins, CGSize(width: finalWidth, height: totalHeight))
  }
}
