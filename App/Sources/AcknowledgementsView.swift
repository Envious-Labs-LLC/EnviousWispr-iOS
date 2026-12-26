import SwiftUI

/// The licences of the code and data the app and keyboard are built from.
struct AcknowledgementsView: View {
  private let blocks = Self.blocks()

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        ForEach(blocks) { block in
          Text(block.text)
            .font(block.isHeading ? .headline : .footnote)
            .padding(.top, block.isHeading ? 16 : 0)
            .accessibilityAddTraits(block.isHeading ? .isHeader : [])
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(20)
      .textSelection(.enabled)
    }
    .background(Color(Palette.background))
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Acknowledgements")
    .navigationBarTitleDisplayMode(.inline)
  }

  private struct Block: Identifiable {
    let id: Int
    let text: AttributedString
    let isHeading: Bool
  }

  /// The file is Markdown wrapped for a wide screen, with the licences' own words fenced.
  private static func blocks() -> [Block] {
    guard let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
      let notices = try? String(contentsOf: url, encoding: .utf8)
    else { return [] }
    var blocks: [Block] = []
    for (index, part) in notices.components(separatedBy: "```").enumerated() {
      let isLicence = index % 2 == 1
      let body = isLicence ? String(part.drop { $0 != "\n" }) : part
      for paragraph in body.components(separatedBy: "\n\n") {
        let text = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        // The file's own title is the screen's.
        guard !text.isEmpty, isLicence || !text.hasPrefix("# ") else { continue }
        let isHeading = !isLicence && text.hasPrefix("#")
        let line = isHeading ? String(text.drop { $0 == "#" || $0 == " " }) : unwrapped(text)
        let shown =
          isLicence
          ? AttributedString(line)
          : (try? AttributedString(markdown: line)) ?? AttributedString(line)
        blocks.append(Block(id: blocks.count, text: shown, isHeading: isHeading))
      }
    }
    return blocks
  }

  /// Joins lines that were only wrapped, and keeps those that end early or are set in, as lists
  /// and names are.
  private static func unwrapped(_ paragraph: String) -> String {
    let lines = paragraph.components(separatedBy: "\n")
    return zip(lines, lines.dropFirst()).reduce(into: lines[0]) { text, pair in
      let isWrapped = pair.0.count > 56 && pair.1.first?.isWhitespace != true
      text += (isWrapped ? " " : "\n") + pair.1
    }
  }
}

#Preview { NavigationStack { AcknowledgementsView() } }
