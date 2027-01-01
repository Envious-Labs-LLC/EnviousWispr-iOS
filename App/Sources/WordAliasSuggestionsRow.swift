import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// Standalone suggestion chips and opt-in AI alias trigger for `WordView`.
/// Shows instant offline CamelCase and initialism splits as the word is typed, and runs a
/// single-word BYOK cloud lookup only when the user explicitly taps "AI suggestions".
struct WordAliasSuggestionsRow: View {
  let word: String
  @Binding var heardAs: String
  let usesNewlineAliases: Bool
  var existingDictionaryTerms: Set<String> = []

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var aiOption: AIOption?
  @State private var aiSuggestions: [String] = []
  @State private var aiTargetWord = ""
  @State private var isLoadingAI = false
  @State private var didFindNoNewAI = false
  @State private var refreshToken = 0
  @State private var aiTask: Task<Void, Never>?

  private struct AIOption: Equatable {
    let provider: CloudPolishProvider
    let model: CloudPolishModel
  }

  private var trimmedWord: String {
    Self.collapseWhitespace(word)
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
    var set = existingDictionaryTerms
    set.formUnion(existingAliases)
    return set
  }

  private func computeDisplayedSuggestions() -> [String] {
    guard !trimmedWord.isEmpty else { return [] }
    let exclusions = excludingSet
    let offline = AliasSuggester.suggestOffline(for: trimmedWord, excluding: exclusions)
    let activeAI: [String] =
      aiTargetWord.caseInsensitiveCompare(trimmedWord) == .orderedSame ? aiSuggestions : []

    var combined: [String] = []
    var seen: Set<String> = []
    let canonicalLower = trimmedWord.lowercased()
    let excludedLower = Set(
      exclusions
        .map { Self.collapseWhitespace($0).lowercased() }
        .filter { !$0.isEmpty }
    )
    let excludedSpaceFolded = Set(
      exclusions
        .map { Self.stripWhitespace($0).lowercased() }
        .filter { !$0.isEmpty }
    )

    for candidate in offline + activeAI {
      let normalized = Self.collapseWhitespace(candidate)
      let lower = normalized.lowercased()
      let folded = Self.stripWhitespace(normalized).lowercased()
      guard !normalized.isEmpty,
        lower != canonicalLower,
        !excludedLower.contains(lower),
        !excludedSpaceFolded.contains(folded),
        seen.insert(lower).inserted
      else { continue }
      combined.append(normalized)
      if combined.count >= AliasSuggester.maximumSuggestions { break }
    }
    return combined
  }

  var body: some View {
    let suggestions = computeDisplayedSuggestions()
    let showAI = aiOption != nil && !trimmedWord.isEmpty

    VStack(alignment: .leading, spacing: 0) {
      // Persistent 0x0 anchor keeps `.task` and notification observers mounted even when hidden.
      Color.clear
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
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
          didFindNoNewAI = false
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

      if !suggestions.isEmpty || showAI {
        VStack(alignment: .leading, spacing: 10) {
          Divider()
          if !suggestions.isEmpty {
            Text("Suggestions")
              .font(.footnote.weight(.medium))
              .quiet()

            WrappingChipsLayout(spacing: 8) {
              ForEach(suggestions, id: \.self) { suggestion in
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
                  Text("AI suggestions")
                    .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color(Palette.accent))
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(.rect)
              }
              .buttonStyle(.borderless)
              .disabled(isLoadingAI)
              .accessibilityIdentifier("suggest aliases")

              if didFindNoNewAI, !isLoadingAI {
                Text("No new suggestions")
                  .font(.footnote)
                  .quiet()
              }

              Text("Tapping AI suggestions sends this word to \(aiOption.provider.name).")
                .font(.footnote)
                .quiet()
            }
          }
        }
        .padding(.top, 10)
      }
    }
  }

  private static func collapseWhitespace(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private static func stripWhitespace(_ text: String) -> String {
    String(text.filter { !$0.isWhitespace })
  }

  private func appendSuggestion(_ suggestion: String) {
    let normalizedSuggestion = Self.collapseWhitespace(suggestion)
    var current = existingAliases
    guard
      !current.contains(where: {
        Self.collapseWhitespace($0).caseInsensitiveCompare(normalizedSuggestion) == .orderedSame
      })
    else {
      return
    }
    didFindNoNewAI = false
    current.append(normalizedSuggestion)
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
    let visibleBefore = Set(
      computeDisplayedSuggestions().map { Self.collapseWhitespace($0).lowercased() }
    )

    aiTask?.cancel()
    isLoadingAI = true
    didFindNoNewAI = false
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
      let visibleAfter = Set(
        computeDisplayedSuggestions().map { Self.collapseWhitespace($0).lowercased() }
      )
      didFindNoNewAI = visibleAfter.subtracting(visibleBefore).isEmpty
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
