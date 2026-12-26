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
  private static func watching(_ reading: FieldReading = reading()) -> FieldWatch {
    var watch = FieldWatch()
    watch.appeared(reading, at: at(0))
    return watch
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
    let asked = watch.ask(startedAt: Self.at(5))
    #expect(!asked)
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
    var watch = Self.watching(marked)
    let asked = watch.ask(startedAt: Self.at(5))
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
    var watch = Self.watching()
    watch.touched(Self.reading(), at: Self.at(6))
    #expect(!watch.isWatching(since: Self.at(5)))
    #expect(watch.isWatching(since: Self.at(7)))
  }

  @Test func aReportWithNothingNewKeepsTheTime() {
    var watch = Self.watching()
    watch.changed(Self.reading(), isOwnEcho: false, at: Self.at(6))
    #expect(watch.isWatching(since: Self.at(5)))
  }

  @Test(arguments: [reading(before: "Hi"), reading(before: "Hello "), reading(field: UUID())])
  func aChangeThatIsNotOursStartsAgain(changed: FieldReading) {
    var watch = Self.watching()
    watch.changed(changed, isOwnEcho: false, at: Self.at(6))
    #expect(!watch.isWatching(since: Self.at(5)))
    #expect(watch.isWatching(since: Self.at(6)))
  }

  @Test func ourOwnEchoKeepsTheTimeAndTakesTheNewText() {
    var watch = Self.watching()
    watch.changed(Self.reading(before: "Hi a"), isOwnEcho: true, at: Self.at(6))
    #expect(Self.verdict(of: [Self.reading(before: "Hi a")], from: watch) == .type)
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
