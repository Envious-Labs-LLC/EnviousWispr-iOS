import EnviousWisprCore
import EnviousWisprDictation
import SwiftUI

/// What was dictated last, on the first page.
struct RecentCard: View {
  @Environment(\.dynamicTypeSize) private var textSize
  /// The one copied a moment ago.
  @State private var copied: UUID?
  private let past = PastDictations.app

  var body: some View {
    let recent = (past.all ?? []).filter(\.isWritten).prefix(2)
    Card(spacing: 0) {
      NavigationLink {
        HistoryView()
      } label: {
        HStack {
          Text("History").font(.headline)
          Spacer()
          Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(Palette.secondaryText))
            .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .accessibilityIdentifier("History")
      ForEach(recent) { item in
        if item.id != recent.first?.id { Color(Palette.line).frame(height: 1) }
        row(item)
      }
    }
    .task(id: copied) {
      guard copied != nil else { return }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { copied = nil }
    }
  }

  private func row(_ item: DictationHistoryItem) -> some View {
    HStack(alignment: .top, spacing: 8) {
      NavigationLink {
        PastDictationView(id: item.id, past: past)
      } label: {
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: item.displayText)
            .lineLimit(textSize.isAccessibilitySize ? 4 : 2)
            .multilineTextAlignment(.leading)
          Text(item.moment)
            .font(.footnote)
            .foregroundStyle(Color(Palette.secondaryText))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
      }
      Button {
        UIPasteboard.general.string = item.displayText
        copied = item.id
        UIAccessibility.announce(String(localized: "Copied"))
      } label: {
        Image(systemName: copied == item.id ? "checkmark" : "doc.on.doc")
          .frame(width: 44, height: 44)
          .contentShape(.rect)
      }
      .foregroundStyle(Color(Palette.accent))
      .accessibilityLabel("Copy")
    }
    .padding(.vertical, 12)
  }
}
