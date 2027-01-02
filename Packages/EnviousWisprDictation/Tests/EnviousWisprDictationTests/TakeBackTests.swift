import Foundation
import Testing

@testable import EnviousWisprDictation

struct TakeBackTests {
  private static let box = UUID()

  private static func reading(
    _ before: String, after: String = "", field: UUID? = box, hasSelection: Bool = false
  ) -> TakeBack.Reading {
    TakeBack.Reading(field: field, before: before, after: after, hasSelection: hasSelection)
  }

  private static func typed(
    _ words: String, on before: String = "", after: String = "", separator: Bool = false
  ) -> TakeBack? {
    TakeBack(words: words, separator: separator, before: before, after: after, field: box)
  }

  @Test func aShortDictationGoesAtOnce() throws {
    var job = try #require(Self.typed(" Running late.", on: "Hi."))
    #expect(job.isShown(in: Self.reading("Hi. Running late.")))
    #expect(job.take(Self.reading("Hi. Running late.")) == " Running late.".count)
    #expect(job.isDone)
  }

  /// iOS shows only the last sentence or paragraph, so a long dictation goes piece by piece.
  @Test func aLongDictationGoesPieceByPiece() throws {
    var job = try #require(Self.typed(" One is here. Two is here. Three is here.", on: "Start."))
    #expect(job.take(Self.reading("Three is here.")) == "Three is here.".count)
    #expect(job.hasStarted)
    #expect(!job.isDone)
    #expect(job.take(Self.reading("Two is here. ")) == "Two is here. ".count)
    // The last piece shows what stood there before the words.
    #expect(job.take(Self.reading("Start. One is here. ")) == " One is here. ".count)
    #expect(job.isDone)
    #expect(job.take(Self.reading("Start.")) == nil)
  }

  @Test func paragraphsAndEmojiAreCountedAsTheyAreDeleted() throws {
    var job = try #require(Self.typed("Family 👨‍👩‍👧‍👦 🇮🇳 👍🏽.\n\nSecond line."))
    #expect(job.take(Self.reading("Second line.")) == 12)
    #expect(job.take(Self.reading("Family 👨‍👩‍👧‍👦 🇮🇳 👍🏽.\n\n")) == 15)
    #expect(job.isDone)
  }

  /// A box at its length limit, say, that already ended with the very words: they cannot be told
  /// apart from what was there, so there is no Undo.
  @Test func wordsThatAlreadyStoodThereAreNotOffered() {
    #expect(Self.typed(" go", on: "say go") == nil)
    #expect(Self.typed(" go", on: "go go") == nil)
    // Nor with a first part of them after what was there.
    #expect(Self.typed(" no no no", on: "no no") == nil)
    #expect(Self.typed("", on: "") == nil)
    #expect(TakeBack(words: "Hi", separator: false, before: "", after: "", field: nil) == nil)
  }

  /// A refused dictation leaves the box as it was, which can end like the dictation's last
  /// sentence.
  @Test func aFirstPieceThatStoodThereAlreadyIsNotTaken() throws {
    var job = try #require(Self.typed(" One. Two.", on: "Say. Two."))
    #expect(job.take(Self.reading("Two.")) == nil)
    #expect(!job.hasStarted)
  }

  /// A box at its length limit takes only the first sentence, and the one before it is the
  /// person's own, the same as the second sentence that never arrived.
  @Test func aBoxThatTookOnlyPartLosesNothingOfItsOwn() throws {
    var job = try #require(Self.typed("出发。等待。出发。", on: "等待。"))
    #expect(job.take(Self.reading("出发。")) == "出发。".count)
    #expect(job.take(Self.reading("等待。")) == nil)
  }

  @Test func aLongDictationIsOfferedThoughOnlyItsEndIsRead() throws {
    let words = (1...24).map { "Sentence number \($0) says something." }.joined(separator: " ")
    let job = try #require(Self.typed(words))
    #expect(job.isShown(in: Self.reading(String(words.suffix(500)))))
    #expect(!job.isShown(in: Self.reading(String(words.suffix(40)))))
    #expect(!job.isShown(in: Self.reading(String(words.prefix(500)))))
  }

  @Test func theSameSentenceTwiceGoesOnlyWhenBothAreShown() throws {
    let job = try #require(Self.typed(" Hello.", on: "Hello."))
    var alone = job
    #expect(alone.take(Self.reading("Hello.")) == nil)
    var both = job
    #expect(both.take(Self.reading("Hello. Hello.")) == " Hello.".count)
  }

  @Test func anotherTextIsNeverTaken() throws {
    let job = try #require(Self.typed(" world", on: "Hello"))
    for reading in [
      Self.reading("Other text world"),  // other text before the same words
      Self.reading("Hello world, and more"),
      Self.reading("Hello world", field: UUID()),
      Self.reading("Hello world", field: nil),
      Self.reading("Hello world", hasSelection: true),
      Self.reading("Hello world", after: "tail"),
      Self.reading(""),
    ] {
      var tried = job
      #expect(tried.take(reading) == nil, "\(reading)")
      #expect(!tried.hasStarted)
    }
  }

  /// The app being typed in rewrote an earlier part: what matched is taken, the rest stays.
  @Test func aChangedEarlierPartStopsTheRest() throws {
    var job = try #require(Self.typed("First thing. Last thing."))
    #expect(job.take(Self.reading("Last thing.")) == "Last thing.".count)
    #expect(job.take(Self.reading("First item. ")) == nil)
    #expect(!job.isDone)
  }

  /// Words typed into the middle of a line get a space of their own, which goes with them.
  @Test func theSpaceTypedAfterTheWordsGoesWithThem() throws {
    var job = try #require(
      Self.typed(" big", on: "Hello", after: "world", separator: true))
    #expect(job.fits(Self.reading("Hello big", after: " ")))
    // Safari also reports the moment before the cursor stepped back over that space.
    #expect(job.fits(Self.reading("Hello big ", after: "world")))
    #expect(!job.fits(Self.reading("Hello big ", after: "other")))
    // One step on, past that space.
    #expect(job.take(Self.reading("Hello big ", after: "world")) == " big".count + 1)
    #expect(job.isDone)
  }

  @Test func withoutTheSpaceAfterTheWordsNothingIsTaken() throws {
    var job = try #require(Self.typed(" big", on: "Hello", after: "world", separator: true))
    #expect(job.take(Self.reading("Hello big", after: "world")) == nil)
    #expect(job.take(Self.reading(" ", after: "world")) == nil)
    #expect(!job.hasStarted)
  }

  @Test func whatFollowedMustStillFollow() throws {
    var job = try #require(Self.typed(" big", on: "Hello", after: " tail words."))
    #expect(job.take(Self.reading("Hello big", after: "")) == nil)
    #expect(job.take(Self.reading("Hello big", after: "other")) == nil)
    // iOS shows what follows only up to the end of a sentence.
    #expect(job.take(Self.reading("Hello big", after: " ")) == " big".count)
  }

  @Test func aReportThatDoesNotFitTakesTheOfferAway() throws {
    let job = try #require(Self.typed(" Running late.", on: "Hi."))
    // The last sentence, or everything.
    #expect(job.fits(Self.reading("Running late.")))
    #expect(job.fits(Self.reading("Hi. Running late.")))
    // The cursor moved, another box, a selection, nothing to see.
    #expect(!job.fits(Self.reading("Hi. Running", after: " late.")))
    #expect(!job.fits(Self.reading("Running late.", field: UUID())))
    #expect(!job.fits(Self.reading("Running late.", hasSelection: true)))
    #expect(!job.fits(Self.reading("")))
    #expect(!job.fits(Self.reading("Running late. And ")))
  }

  /// The readings are those measured at the end of a line with more lines below it.
  @Test func knowsWhenAskingMovedTheCursorOn() {
    let asked = Self.reading("It ends here.")
    #expect(TakeBack.moved(from: asked, to: Self.reading("It ends here.\n", after: "Bottom line")))
    #expect(TakeBack.moved(from: asked, to: Self.reading("It ends here.\n")))
    // At the end of the text nothing moves, whatever iOS then shows.
    #expect(!TakeBack.moved(from: asked, to: Self.reading("It ends here.")))
    #expect(!TakeBack.moved(from: asked, to: Self.reading("Something else.")))
    #expect(!TakeBack.moved(from: asked, to: nil))
    #expect(
      !TakeBack.moved(
        from: Self.reading("Two lines.\n\n"), to: Self.reading("Two lines.\n\n")))
    #expect(!TakeBack.moved(from: Self.reading(""), to: Self.reading("Line one.\n")))
    // On an empty line at the end of the text iOS shows the line break alone.
    #expect(!TakeBack.moved(from: Self.reading("Shopping list:\n"), to: Self.reading("\n")))
    // With text after the cursor the step always moves.
    #expect(TakeBack.moved(from: Self.reading("Hello", after: " world"), to: nil))
  }

  @Test func multilineBulletedListGoesPieceByPieceAcrossLineBreaks() throws {
    let words = "\n- Milk\n- Eggs\n- Bread"
    var job = try #require(Self.typed(words, on: "Shopping list:"))
    #expect(job.isShown(in: Self.reading("Shopping list:\n- Milk\n- Eggs\n- Bread")))
    #expect(job.fits(Self.reading("- Bread")))

    #expect(job.take(Self.reading("- Bread")) == "- Bread".count)
    #expect(!job.isDone)
    #expect(job.take(Self.reading("- Eggs\n")) == "- Eggs\n".count)
    #expect(!job.isDone)
    #expect(job.take(Self.reading("Shopping list:\n- Milk\n")) == "\n- Milk\n".count)
    #expect(job.isDone)
    #expect(job.take(Self.reading("Shopping list:")) == nil)
  }

  @Test func multilineNumberedListWithTrailingTextTakesBackCleanly() throws {
    let words = "1. First item\n2. Second item\n3. Third item"
    var job = try #require(Self.typed(words, on: "Plan:\n", after: "\nLater"))
    let asked = Self.reading(
      "Plan:\n1. First item\n2. Second item\n3. Third item", after: "\nLater")
    #expect(job.isShown(in: asked))
    #expect(TakeBack.moved(from: asked, to: Self.reading("3. Third item\n", after: "Later")))
    #expect(
      TakeBack.moved(
        from: Self.reading("Plan:\n1. First item\n2. Second item"),
        to: Self.reading("Plan:\n1. First item\n2. Second item\n")))

    #expect(job.take(Self.reading("3. Third item", after: "\nLater")) == "3. Third item".count)
    #expect(
      job.take(Self.reading("2. Second item\n", after: "\nLater")) == "2. Second item\n".count)
    #expect(
      job.take(Self.reading("Plan:\n1. First item\n", after: "\nLater"))
        == "1. First item\n".count)
    #expect(job.isDone)
  }

  @Test func multilineListNeverRemovesPreExistingMatchingItem() throws {
    #expect(Self.typed("- Bread", on: "Notes:\n- Bread") == nil)
    var job = try #require(Self.typed("- Milk\n- Bread", on: "Notes:\n- Bread\n"))
    // When iOS only reports "- Bread", it could have stood in `before` already if `before` ended
    // with "- Bread" without the trailing newline.
    #expect(job.take(Self.reading("- Bread")) == "- Bread".count)
    #expect(job.take(Self.reading("Notes:\n- Bread\n- Milk\n")) == "- Milk\n".count)
    #expect(job.isDone)
  }
}
