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

  @Test func typesWhenNothingChangedAndIOSAnswersWithTheSameBox() {
    let watch = Self.watching()
    #expect(watch.mayAsk(startedAt: Self.at(5)))
    #expect(watch.verdict(startedAt: Self.at(5), answer: Self.reading()) == .type)
  }

  @Test func holdsBackWhenTheDictationBeganBeforeTheKeyboardCameUp() {
    var watch = FieldWatch()
    watch.appeared(Self.reading(), at: Self.at(10))
    #expect(!watch.mayAsk(startedAt: Self.at(5)))
  }

  @Test func holdsBackWithoutAnAnswer() {
    #expect(Self.watching().verdict(startedAt: Self.at(5), answer: nil) == .hold)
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
    #expect(Self.watching().verdict(startedAt: Self.at(5), answer: answer) == .hold)
  }

  @Test(arguments: ["Hi \n", "Hi \r\n", "Hi \u{2029}"])
  func stepsBackFromTheNextLine(before: String) {
    let answer = Self.reading(before: before, after: "next line")
    #expect(Self.watching().verdict(startedAt: Self.at(5), answer: answer) == .stepBackThenType)
  }

  @Test func holdsBackFromALineBreakAtTheStartOfABox() {
    let watch = Self.watching(Self.reading(before: ""))
    #expect(watch.verdict(startedAt: Self.at(5), answer: Self.reading(before: "\n")) == .hold)
  }

  @Test(
    arguments: [
      reading(field: nil), reading(after: "there"), reading(hasSelection: true),
      reading(isPrivate: true),
    ])
  func neverAsksFrom(marked: FieldReading) {
    #expect(!Self.watching(marked).mayAsk(startedAt: Self.at(5)))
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
    #expect(watch.verdict(startedAt: Self.at(5), answer: Self.reading(before: "Hi a")) == .type)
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
    #expect(Self.watching(empty).verdict(startedAt: Self.at(5), answer: empty) == .type)
  }
}
