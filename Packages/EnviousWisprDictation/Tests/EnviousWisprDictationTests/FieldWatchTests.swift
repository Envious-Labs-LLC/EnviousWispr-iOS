import Foundation
import Testing

@testable import EnviousWisprDictation

struct FieldWatchTests {
  private static let box = UUID()

  private static func reading(
    field: UUID? = box, keyboardType: Int = 0, returnKeyType: Int = 0, before: String = "Hi ",
    after: String = "", hasSelection: Bool = false, isPrivate: Bool = false
  ) -> FieldReading {
    FieldReading(
      field: field, keyboardType: keyboardType, returnKeyType: returnKeyType, before: before,
      after: after, hasSelection: hasSelection, isPrivate: isPrivate)
  }

  private static func at(_ seconds: Double) -> Date {
    Date(timeIntervalSinceReferenceDate: seconds)
  }

  /// On screen in `reading` from second 0.
  private static func onScreen(_ reading: FieldReading = reading()) -> FieldWatch {
    var watch = FieldWatch()
    watch.appeared(reading, at: at(0))
    return watch
  }

  /// The same, once iOS has answered `answer` as a dictation began at second 5.
  private static func watching(
    _ reading: FieldReading = reading(), answer: FieldReading? = nil
  ) -> FieldWatch {
    var watch = onScreen(reading)
    _ = watch.askAtStart(of: at(5))
    watch.changed(answer ?? reading, isOwnEcho: false, at: at(5))
    _ = watch.answeredAtStart(of: at(5))
    return watch
  }

  /// What iOS's `answer` at the start of a dictation asks of the keyboard.
  private static func start(
    of reading: FieldReading = reading(), answer: FieldReading
  ) -> StartVerdict {
    var watch = onScreen(reading)
    _ = watch.askAtStart(of: at(5))
    watch.changed(answer, isOwnEcho: false, at: at(5))
    return watch.answeredAtStart(of: at(5))
  }

  /// What happens to the words of a dictation that began at second 5 when iOS answers `reports`.
  private static func verdict(
    of reports: [FieldReading], from watch: FieldWatch = watching()
  ) -> FieldVerdict {
    var watch = watch
    guard watch.ask(startedAt: at(5)) else { return .hold }
    for report in reports { watch.changed(report, isOwnEcho: false, at: at(8)) }
    return watch.answered(at: at(9))
  }

  @Test func typesWhenNothingChangedAndIOSAnswersWithTheSameBox() {
    #expect(Self.verdict(of: [Self.reading()]) == .type)
  }

  @Test func holdsBackWhenTheDictationBeganBeforeTheKeyboardCameUp() {
    var watch = FieldWatch()
    watch.appeared(Self.reading(), at: Self.at(10))
    let asked = watch.askAtStart(of: Self.at(5))
    #expect(!asked)
    #expect(!watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test func holdsBackWithoutAnAnswerAtTheStart() {
    var watch = Self.onScreen()
    let asked = watch.askAtStart(of: Self.at(5))
    #expect(asked)
    let verdict = watch.answeredAtStart(of: Self.at(5))
    #expect(verdict == .done)
    #expect(!watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test func holdsBackWhenTheWordsComeBeforeTheAnswerAtTheStart() {
    var watch = Self.onScreen()
    let asked = watch.askAtStart(of: Self.at(5))
    #expect(asked)
    let again = watch.ask(startedAt: Self.at(5))
    #expect(!again)
  }

  // What was typed since iOS last reported, or a box touched on a web page, is not heard of until
  // iOS is asked, so its answer at the start replaces what the keyboard believed.
  @Test(
    arguments: [
      reading(before: "Hi there "), reading(before: ""), reading(field: UUID()),
      reading(keyboardType: 7),
    ])
  func takesTheAnswerAtTheStartForTheBox(answer: FieldReading) {
    let watch = Self.watching(Self.reading(), answer: answer)
    #expect(Self.verdict(of: [answer], from: watch) == .type)
    #expect(Self.verdict(of: [Self.reading()], from: watch) == .hold)
  }

  @Test(
    arguments: [
      reading(hasSelection: true), reading(isPrivate: true), reading(field: nil),
    ])
  func holdsBackFromWhatIOSAnswersAtTheStart(answer: FieldReading) {
    let watch = Self.watching(Self.reading(), answer: answer)
    #expect(Self.verdict(of: [answer], from: watch) == .hold)
  }

  @Test func movesBackWhenAskingAtTheStartWentIntoTheText() {
    let answer = Self.reading(before: "Hi t", after: "here")
    #expect(Self.start(answer: answer) == .stepBack)
    let watch = Self.watching(answer: answer)
    #expect(!watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test func stepsBackFromTheNextLineAtTheStartAndAsksAgain() {
    var watch = Self.onScreen()
    let asked = watch.askAtStart(of: Self.at(5))
    #expect(asked)
    watch.changed(
      Self.reading(before: "Hi \n", after: "next line"), isOwnEcho: false, at: Self.at(5))
    let verdict = watch.answeredAtStart(of: Self.at(5))
    #expect(verdict == .stepBackAndAsk)
    let again = watch.askAtStart(of: Self.at(5))
    #expect(again)
    watch.changed(Self.reading(), isOwnEcho: false, at: Self.at(5))
    let second = watch.answeredAtStart(of: Self.at(5))
    #expect(second == .done)
    #expect(watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test func asksOnceAtTheStartOfADictation() {
    var watch = Self.watching()
    let again = watch.askAtStart(of: Self.at(5))
    #expect(!again)
  }

  @Test func theNextDictationIsAskedAboutAfresh() {
    var watch = Self.watching()
    #expect(!watch.mayAsk(startedAt: Self.at(20)))
    let asked = watch.askAtStart(of: Self.at(20))
    #expect(asked)
  }

  @Test func aKeyTouchedAfterTheStartHoldsTheWords() {
    var watch = Self.watching()
    watch.touched(Self.reading(), at: Self.at(6))
    #expect(!watch.mayAsk(startedAt: Self.at(5)))
    let asked = watch.askAtStart(of: Self.at(5))
    #expect(!asked)
  }

  @Test func newTextEchoedBackAfterTheStartHoldsTheWords() {
    var watch = Self.watching()
    watch.changed(Self.reading(before: "Hi a"), isOwnEcho: true, at: Self.at(6))
    #expect(!watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test func holdsBackWithoutAnAnswer() {
    #expect(Self.verdict(of: []) == .hold)
  }

  @Test func theLastReportIsTheAnswer() {
    #expect(Self.verdict(of: [Self.reading(), Self.reading(field: UUID())]) == .hold)
    #expect(Self.verdict(of: [Self.reading(before: "Hi"), Self.reading()]) == .type)
  }

  @Test(
    arguments: [
      reading(field: UUID()), reading(field: nil), reading(keyboardType: 7),
      reading(returnKeyType: 4), reading(before: "Hi"), reading(before: ""),
      reading(before: "Hi \n\n"), reading(before: "Ho \n"), reading(before: "Hi x"),
      reading(field: UUID(), before: "Hi \n"), reading(keyboardType: 7, before: "Hi \n"),
      reading(before: "Hi \n", hasSelection: true), reading(after: "there"),
      reading(hasSelection: true), reading(isPrivate: true),
    ])
  func holdsBackWhenTheAnswerDiffers(answer: FieldReading) {
    #expect(Self.verdict(of: [answer]) == .hold)
  }

  @Test(arguments: ["Hi \n", "Hi \r\n", "Hi \u{2029}"])
  func stepsBackFromTheNextLine(before: String) {
    let answer = Self.reading(before: before, after: "next line")
    #expect(Self.verdict(of: [answer]) == .stepBackThenType)
  }

  @Test func holdsBackFromALineBreakAtTheStartOfABox() {
    let watch = Self.watching(Self.reading(before: ""))
    #expect(Self.verdict(of: [Self.reading(before: "\n")], from: watch) == .hold)
  }

  @Test(
    arguments: [
      reading(field: nil), reading(after: "there"), reading(hasSelection: true),
      reading(isPrivate: true),
    ])
  func neverAsksFrom(marked: FieldReading) {
    var watch = Self.onScreen(marked)
    let asked = watch.askAtStart(of: Self.at(5))
    #expect(!asked)
  }

  @Test func holdsBackWhenAKeyIsTouchedOrTheKeyboardGoesWhileAsking() {
    let interruptions: [(inout FieldWatch) -> Void] = [
      { $0.touched(Self.reading(), at: Self.at(7)) },
      { $0.disappeared() },
      { $0.leftForeground() },
      { $0.appeared(Self.reading(), at: Self.at(7)) },
    ]
    for interrupt in interruptions {
      var watch = Self.watching()
      let asked = watch.ask(startedAt: Self.at(5))
      #expect(asked)
      interrupt(&watch)
      watch.changed(Self.reading(), isOwnEcho: false, at: Self.at(8))
      let verdict = watch.answered(at: Self.at(9))
      #expect(verdict == .hold)
    }
  }

  @Test func anAnswerFromAnotherBoxStartsTheTimeThere() {
    var watch = Self.watching()
    let asked = watch.ask(startedAt: Self.at(5))
    #expect(asked)
    watch.changed(Self.reading(field: UUID()), isOwnEcho: false, at: Self.at(8))
    let verdict = watch.answered(at: Self.at(9))
    #expect(verdict == .hold)
    #expect(!watch.isWatching(since: Self.at(5)))
    #expect(watch.isWatching(since: Self.at(10)))
  }

  @Test func aTouchedKeyMakesTheWordsNoLongerDue() {
    var watch = Self.onScreen()
    watch.touched(Self.reading(), at: Self.at(6))
    #expect(!watch.isWatching(since: Self.at(5)))
    #expect(watch.isWatching(since: Self.at(7)))
  }

  @Test func aReportWithNothingNewKeepsTheTimeAndTheAnswer() {
    var watch = Self.watching()
    watch.changed(Self.reading(), isOwnEcho: false, at: Self.at(6))
    #expect(watch.isWatching(since: Self.at(5)))
    #expect(watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test(arguments: [reading(before: "Hi"), reading(before: "Hello "), reading(field: UUID())])
  func aChangeThatIsNotOursStartsAgain(changed: FieldReading) {
    var watch = Self.watching()
    watch.changed(changed, isOwnEcho: false, at: Self.at(6))
    #expect(!watch.isWatching(since: Self.at(5)))
    #expect(watch.isWatching(since: Self.at(6)))
  }

  @Test func ourOwnEchoKeepsTheTimeAndTakesTheNewText() {
    var watch = Self.onScreen()
    watch.changed(Self.reading(before: "Hi a"), isOwnEcho: true, at: Self.at(1))
    #expect(watch.isWatching(since: Self.at(1)))
    _ = watch.askAtStart(of: Self.at(5))
    watch.changed(Self.reading(before: "Hi a"), isOwnEcho: false, at: Self.at(5))
    let verdict = watch.answeredAtStart(of: Self.at(5))
    #expect(verdict == .done)
    #expect(watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test func anEchoFromAnotherBoxStartsAgain() {
    var watch = Self.watching()
    watch.changed(Self.reading(field: UUID()), isOwnEcho: true, at: Self.at(6))
    #expect(!watch.isWatching(since: Self.at(5)))
  }

  @Test func leavingTheForegroundForgets() {
    var watch = Self.watching()
    watch.leftForeground()
    #expect(!watch.isWatching(since: Self.at(5)))
  }

  @Test func aKeyboardOffScreenMarksNothing() {
    var watch = Self.watching()
    watch.disappeared()
    watch.touched(Self.reading(), at: Self.at(1))
    watch.changed(Self.reading(before: "Yo "), isOwnEcho: false, at: Self.at(2))
    #expect(!watch.isWatching(since: Self.at(5)))
  }

  @Test func aFieldWithoutAnIdentifierIsNotMarked() {
    var watch = Self.watching()
    watch.changed(Self.reading(field: nil), isOwnEcho: false, at: Self.at(1))
    #expect(!watch.isWatching(since: Self.at(5)))
  }

  @Test func twoEmptyBoxesOfOneKindLookAlike() {
    let empty = Self.reading(before: "")
    #expect(Self.verdict(of: [empty], from: Self.watching(empty)) == .type)
  }

  // Undo tapped at second 4 deletes until second 8. The keyboard asks nothing meanwhile.

  @Test func wordsOfADictationThatBeganWhileUndoDeletedAreTyped() {
    var watch = Self.onScreen(Self.reading(before: "Hi there"))
    watch.touched(Self.reading(before: "Hi there"), at: Self.at(4))
    watch.tookBack(Self.reading(), isDone: true, at: Self.at(8))
    let asked = watch.askAtStart(of: Self.at(5))
    #expect(asked)
    watch.changed(Self.reading(), isOwnEcho: false, at: Self.at(8))
    _ = watch.answeredAtStart(of: Self.at(5))
    #expect(Self.verdict(of: [Self.reading()], from: watch) == .type)
  }

  @Test func wordsOfADictationThatBeganBeforeTheUndoTapWait() {
    var watch = Self.watching(Self.reading(before: "Hi there"))
    watch.touched(Self.reading(before: "Hi there"), at: Self.at(6))
    watch.tookBack(Self.reading(), isDone: true, at: Self.at(8))
    #expect(Self.verdict(of: [Self.reading()], from: watch) == .hold)
  }

  @Test func undoThatEndsInAnotherBoxStartsTheTimeThere() {
    var watch = Self.onScreen()
    watch.touched(Self.reading(), at: Self.at(4))
    watch.tookBack(Self.reading(field: UUID()), isDone: true, at: Self.at(8))
    #expect(!watch.isWatching(since: Self.at(5)))
  }

  @Test func leavingTheAppWhileUndoDeletesStillForgets() {
    var watch = Self.onScreen()
    watch.touched(Self.reading(), at: Self.at(4))
    watch.leftForeground()
    watch.tookBack(Self.reading(), isDone: true, at: Self.at(8))
    #expect(!watch.isWatching(since: Self.at(9)))
  }

  @Test func undoStoppedShortStartsTheTimeAgain() {
    var watch = Self.onScreen()
    watch.touched(Self.reading(), at: Self.at(4))
    watch.tookBack(Self.reading(), isDone: false, at: Self.at(8))
    #expect(!watch.isWatching(since: Self.at(5)))
    #expect(watch.isWatching(since: Self.at(9)))
  }

  @Test func undoStoppedShortByLeavingTheAppStillForgets() {
    var watch = Self.onScreen()
    watch.touched(Self.reading(), at: Self.at(4))
    watch.leftForeground()
    watch.tookBack(Self.reading(), isDone: false, at: Self.at(8))
    #expect(!watch.isWatching(since: Self.at(9)))
  }

  // How long the keyboard waits for the answer, in milliseconds after asking.

  @Test(
    arguments: [
      ([], 500), ([3], 100), ([3, 80], 130), ([3, 160], 210), ([480], 500),
    ] as [([Int], Int)])
  func waitsUntilTheReportsStop(reports: [Int], ends: Int) {
    let asked = ContinuousClock.now
    var wait = AnswerWait(asked: asked)
    for report in reports { wait.heard(at: asked.advanced(by: .milliseconds(report))) }
    #expect(wait.ends == asked.advanced(by: .milliseconds(ends)))
  }
}
