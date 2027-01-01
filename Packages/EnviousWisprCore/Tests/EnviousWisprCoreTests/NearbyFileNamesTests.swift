import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("Cursor-box file name matching")
struct NearbyFileNamesTests {
  private let english = Locale(identifier: "en_US")

  private static let window = NearbyFileNames(
    texts: [
      "package.json\nREADME.md\nnode.js\nbudget.pdf",
      "Q3_forecast.xlsx",
      "Meeting notes.docx - Word",
      "src/app/SessionStore.swift:42",
      "0042_drop_flags.sql",
      "invoice_march.pdf",
      "user_guide.pdf",
      "user_guide_v2.pdf",
      "photo.png",
      "photo.jpg",
      "old_sync.rb",
      "PnL-draft.xlsx",
      "invoice_parser.go",
      ".gitignore",
      ".eslintrc.json",
      ".prettierrc.yaml",
      "café notes.txt",
      "Icon@2x.png",
      "He came at 9 a.m. to see example.com",
    ])

  private func write(_ said: String, saved: [String] = []) -> String {
    Self.window.applying(to: said, saved: saved)
  }

  private func typed(
    _ words: String, before: String = "", selected: String = "", after: String = "",
    takesLetters: Bool = true, locale: Locale? = nil, savedWords: [String] = []
  ) -> String {
    NearbyWriting.text(
      words,
      in: .init(before: before, selected: selected, after: after, takesLetters: takesLetters),
      locale: locale ?? english,
      savedWords: savedWords)
  }

  @Test(
    "A visible file name that was said with its ending is written as shown",
    arguments: [
      ("Open session store dot swift.", "Open SessionStore.swift."),
      ("Open session store.swift, please.", "Open SessionStore.swift, please."),
      (
        "Look at zero zero forty two underscore drop flags dot SQL.",
        "Look at 0042_drop_flags.sql."
      ),
      ("Send the meeting notes dot docx to Ana.", "Send the Meeting notes.docx to Ana."),
      ("Open user guide version two dot P D F.", "Open user_guide_v2.pdf."),
      ("Use photo dot jpeg.", "Use photo.jpg."),
      ("Edit package dot json.", "Edit package.json."),
      ("Open dot gitignore.", "Open .gitignore."),
      ("dot gitignore", ".gitignore"),
      ("Open dot eslintrc dot json.", "Open .eslintrc.json."),
      ("Edit dot prettierrc dot yaml.", "Edit .prettierrc.yaml."),
      ("Open .eslintrc.json.", "Open .eslintrc.json."),
      ("Open cafe notes dot txt.", "Open café notes.txt."),
      ("Open icon two x dot PNG.", "Open Icon@2x.png."),
      ("I think package Jason still pins it.", "I think package.json still pins it."),
      ("Check the version in package Jason.", "Check the version in package.json."),
      ("Update the README MD with it.", "Update the README.md with it."),
      (
        "Attached is invoice March PDF, payable now.",
        "Attached is invoice_march.pdf, payable now."
      ),
      ("Port the logic from old sync.abi.", "Port the logic from old_sync.rb."),
      ("Write a test for invoice pass at.go first.", "Write a test for invoice_parser.go first."),
      ("Use P&L draft dot xlsx.", "Use PnL-draft.xlsx."),
      ("Why does `session-store.swift` fail?", "Why does SessionStore.swift fail?"),
    ])
  func writesVisibleFileName(said: String, expected: String) {
    #expect(write(said) == expected)
  }

  @Test("NearbyWriting converts visible file names in English letter boxes only")
  func nearbyWritingHonorsTakesLettersAndLocale() {
    let box = "See SessionStore.swift and package.json and .gitignore"
    #expect(typed("open session store dot swift", before: box) == "open SessionStore.swift")
    #expect(typed("edit package dot json", after: box) == "edit package.json")
    #expect(typed("open dot gitignore", selected: box) == "open .gitignore")
    #expect(
      typed("edit package dot json", before: box, takesLetters: false) == "edit package dot json")
    #expect(
      typed("open dot gitignore", before: box, takesLetters: false) == "open dot gitignore")
    #expect(
      !typed("open session store dot swift", before: box, takesLetters: false)
        .contains("SessionStore.swift"))
    #expect(
      typed("open session store dot swift", before: box, locale: Locale(identifier: "de_DE"))
        == "open session store dot swift")
    #expect(
      typed("session store dot swift.", before: "Yesterday I finally updated SessionStore.swift.")
        == "SessionStore.swift.")
    #expect(
      typed(
        "Open project notes dot docx.",
        before: "Yesterday I finally updated Meeting notes.docx.")
        == "Open project notes dot docx.")
    #expect(
      typed("Open banner three x dot webp.", before: "Check Banner@3X.webp.")
        == "Open Banner@3X.webp.")
  }

  @Test(
    "Web TLDs and URL tokens never convert into file names",
    arguments: [
      ("example.com", "visit example dot com"),
      ("example.org", "visit example dot org"),
      ("example.net", "visit example dot net"),
      ("example.io", "visit example dot io"),
      ("example.ai", "visit example dot ai"),
      ("example.dev", "visit example dot dev"),
      ("https://docs.rs/tokio", "open tokio dot rs"),
      ("https://my-tool.sh/install", "run install dot sh"),
      ("www.example.rs/docs", "open docs dot rs"),
      ("alex@2x.com", "email alex at two x dot com"),
    ])
  func excludesWebTLDsAndURLs(text: String, said: String) {
    #expect(NearbyFileNames(texts: [text]).isEmpty)
    #expect(NearbyFileNames(texts: [text]).applying(to: said) == said)
    #expect(typed(said, before: "See \(text)") == said)
  }

  @Test("Single and multi-word savedWords are never overridden by visible file names")
  func savedWordsWin() {
    #expect(
      write("Open invoice pass at.go.", saved: ["Invoice Pass"]) == "Open invoice pass at.go.")
    #expect(write("Open session store.swift.", saved: ["Swift"]) == "Open SessionStore.swift.")
    #expect(
      write("Open my invoice pass at.go.", saved: ["My Invoice Pass"])
        == "Open my invoice pass at.go.")
    #expect(
      typed(
        "Open Kellar dot swift.", before: "See Keller.swift", savedWords: ["Kellar.swift"])
        == "Open Kellar dot swift.")
    #expect(
      typed(
        "Open Brian Keller dot swift.", before: "See Kellar.swift",
        savedWords: ["Brian Keller"]) == "Open Brian Keller dot swift.")
    #expect(
      typed(
        "Open Brian Keller dot swift.", before: "See Keller.swift.",
        savedWords: ["Brian Kellar"]) == "Open Brian Keller dot swift.")
    #expect(
      typed(
        "Open McDonald dot swift.", before: "See mcdonald.swift.",
        savedWords: ["McDonald"]) == "Open McDonald dot swift.")
    #expect(
      typed(
        "Open the Session Store.", before: "See SessionStore.swift.",
        savedWords: ["Session Store"]) == "Open the Session Store.")
  }

  @Test("startsWithDotfile identifies leading-dot filenames and ignores punctuation")
  func detectsLeadingDotfiles() {
    #expect(NearbyFileNames.startsWithDotfile(".gitignore"))
    #expect(NearbyFileNames.startsWithDotfile(".env"))
    #expect(NearbyFileNames.startsWithDotfile(".eslintrc.json"))
    #expect(NearbyFileNames.startsWithDotfile(".prettierrc.yaml"))
    #expect(NearbyFileNames.startsWithDotfile(".gitignore is updated"))
    #expect(!NearbyFileNames.startsWithDotfile(". Hello"))
    #expect(!NearbyFileNames.startsWithDotfile("..."))
    #expect(!NearbyFileNames.startsWithDotfile(".swift"))
    #expect(!NearbyFileNames.startsWithDotfile(".com"))
    #expect(NearbyWriting.startsWithDotfile(".gitignore"))
    #expect(!NearbyWriting.startsWithDotfile("..."))
  }

  @Test(
    "A name with marks that make a terminal run something stays as it was spoken",
    arguments: [
      "a * b.txt", "a $(id) b.txt", "a `id` b.txt", "a ; id b.txt", "a | id b.txt", "a > b.txt",
      "a \"id b.txt", "a ~ b.txt", "a !! b.txt", "a [!x] b.txt", "a {,} b.txt", "a \u{1B} b.txt",
      "a ;\u{301} b.txt",
    ])
  func leavesCommandMarksOut(file: String) {
    let said = file.replacing(/[^a-z.]+/, with: " ").replacing(".", with: " dot ")
    let edits = NearbyFileNames(texts: [file]).edits(in: said)
    #expect(!edits.contains { $0.shown == file })
  }

  @Test(
    "An ordinary name with spaces and marks is still written as shown",
    arguments: [
      ("Q&A notes.docx", "Open Q&A notes dot docx.", "Open Q&A notes.docx."),
      ("Ana's plan (final).pdf", "Open Ana's plan final dot PDF.", "Open Ana's plan (final).pdf."),
      ("Invoice #42.pdf", "Open invoice 42 dot PDF.", "Open Invoice #42.pdf."),
      ("Budget [Final].pdf", "Send budget final dot PDF.", "Send Budget [Final].pdf."),
      ("[Draft] Budget.pdf", "Send draft budget dot PDF.", "Send draft Budget.pdf."),
      ("Notes\u{202F}PM.png", "Open notes PM dot PNG.", "Open Notes\u{202F}PM.png."),
    ])
  func keepsOrdinaryMarks(file: String, said: String, expected: String) throws {
    let edit = try #require(NearbyFileNames(texts: [file]).edits(in: said).first)
    #expect(said.replacingCharacters(in: edit.range, with: edit.shown) == expected)
  }

  @Test(
    "Other words stay as they were spoken",
    arguments: [
      "Open invoice_april.pdf, not the other one.",
      "Create session_store_tests.swift next.",
      "Open the user guide v3.pdf.",
      "Open project notes dot docx.",
      "Open project notes dot txt.",
      "Export the user guide to PDF.",
      "Send me the budget PDF.",
      "The package Jason sent has arrived.",
      "Put it in the session store.",
      "We should rebuild this on Node.js.",
      "Meet me at 9 A.M. at example.com.",
      "Look at stringphoto.png.",
      "Open meeting photo.gif.",
    ])
  func leavesOtherWordsAlone(said: String) {
    #expect(write(said) == said)
  }

  @Test("Two case variants remain candidates and tie safely without dropping either")
  func keepsCaseVariantsAndTiesSafely() {
    let logoNames = NearbyFileNames(texts: ["Logo.PNG", "Logo.png"])
    #expect(logoNames.edits(in: "Open logo dot png.").isEmpty)
    #expect(logoNames.edits(in: "Open Logo.PNG.").isEmpty)
    #expect(logoNames.edits(in: "Open Logo.png.").isEmpty)

    let exactDuplicates = NearbyFileNames(texts: ["Logo.PNG", "Logo.PNG"])
    #expect(exactDuplicates.edits(in: "Open logo dot png.").map(\.shown) == ["Logo.PNG"])

    let packageNames = NearbyFileNames(texts: ["package.JSON", "package.json"])
    #expect(packageNames.edits(in: "Open package dot JSON.").isEmpty)
  }

  @Test(
    "Plain words that sound like a visible file name stay",
    arguments: [
      ("contact.json", "Please contact Jason about it."),
      ("settings.json", "Which settings Jason likes is a mystery."),
      ("package.json", "I got a new package Jason sent."),
      ("package.json", "The large brown package Jason sent arrived yesterday."),
      ("front_door.lock", "The front door lock is broken."),
      ("api_client.go", "Let the API client go first."),
      ("release_notes.pages", "The release notes pages are too long."),
      ("a.pdf", "Add a dot. PDF exports take longer."),
      ("release_notes.pdf", "Please send the release notes\nPDF exports take longer."),
    ])
  func leavesPlainWordsAlone(file: String, said: String) {
    #expect(NearbyFileNames(texts: [file]).edits(in: said).isEmpty)
  }

  @Test("Two names that sound the same change nothing")
  func leavesATieAlone() {
    let names = NearbyFileNames(texts: ["session-store.ts", "SessionStore.ts"])
    #expect(names.edits(in: "Open session store dot ts.").isEmpty)
  }

  #if os(macOS)
    @Test("NearbyFileNames never imports NaturalLanguage or uses NLEmbedding")
    func neverUsesNaturalLanguageEmbedding() throws {
      let sourceURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources", isDirectory: true)
        .appendingPathComponent("EnviousWisprCore", isDirectory: true)
        .appendingPathComponent("Nearby", isDirectory: true)
        .appendingPathComponent("NearbyFileNames.swift")
      let source = try String(contentsOf: sourceURL, encoding: .utf8)
      #expect(source.contains("NaturalLanguage") == false)
      #expect(source.contains("NLEmbedding") == false)
    }
  #endif
}
