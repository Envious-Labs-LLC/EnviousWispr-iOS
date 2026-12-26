import Foundation

/// The field the keyboard types into, as its keys already read it. Held in memory only, never
/// written down: it carries what the person typed.
public struct FieldReading: Equatable, Sendable {
  /// The field's `documentIdentifier`. Nil while the app being typed in is replacing its state.
  public let field: UUID?
  public let keyboardType: Int
  public let returnKeyType: Int
  public let before: String
  public let after: String
  public let hasSelection: Bool
  /// A password or one time code field.
  public let isPrivate: Bool

  public init(
    field: UUID?, keyboardType: Int, returnKeyType: Int, before: String, after: String,
    hasSelection: Bool, isPrivate: Bool
  ) {
    self.field = field
    self.keyboardType = keyboardType
    self.returnKeyType = returnKeyType
    self.before = before
    self.after = after
    self.hasSelection = hasSelection
    self.isPrivate = isPrivate
  }

  /// iOS says which box the cursor is really in only when asked to move it one on, which leaves
  /// the cursor where it was only at the end of the text. A web page reports nothing by itself when
  /// another of its boxes is touched.
  public var canAskAgain: Bool { field != nil && after.isEmpty && !hasSelection }
}

/// What to do with the words once iOS has answered.
public enum FieldVerdict: Equatable, Sendable {
  case type
  /// At the end of a line iOS says nothing follows the cursor, so asking moved it onto the next
  /// line. Move it one back first.
  case stepBackThenType
  case hold
}

/// Whether the words of a dictation started outside the keyboard may type themselves: the keyboard
/// has been on screen in one field, with nothing touched, since before the dictation began, and
/// iOS still answers with that field. Anything unknown counts as no. Not for the keyboard's own
/// dictation: asking would drop a web page selection, which the keyboard cannot see.
public struct FieldWatch: Sendable {
  private var isOnScreen = false
  private var mark: (since: Date, reading: FieldReading)?
  /// Set from asking iOS about the box until its answer is taken.
  private var question: Question?

  private struct Question {
    var answer: FieldReading?
  }

  public init() {}

  public mutating func appeared(_ reading: FieldReading, at now: Date) {
    isOnScreen = true
    start(reading, at: now)
  }

  /// An old keyboard object outlives its field and still hears the app being typed in, so one
  /// that is off screen marks nothing.
  public mutating func disappeared() {
    isOnScreen = false
    forget()
  }

  /// The app being typed in went to the background: another app, Home or the lock.
  public mutating func leftForeground() {
    forget()
  }

  /// A key, the trackpad, a button of ours, or words we typed.
  public mutating func touched(_ reading: FieldReading, at now: Date) {
    start(reading, at: now)
  }

  /// The field reported a change. Our own typing coming back keeps the time of the mark. While iOS
  /// is being asked about the box, a report is its answer and the last one counts.
  public mutating func changed(_ reading: FieldReading, isOwnEcho: Bool, at now: Date) {
    if question != nil {
      question?.answer = reading
      return
    }
    guard let marked = mark, marked.reading.field == reading.field, isOwnEcho else {
      if mark?.reading != reading { start(reading, at: now) }
      return
    }
    mark = (marked.since, reading)
  }

  /// Whether this keyboard has watched one field, untouched, since before `start`.
  public func isWatching(since start: Date) -> Bool {
    mark.map { $0.since <= start } ?? false
  }

  /// Whether it is worth asking iOS about the box, for words of a dictation that began at `start`.
  public func mayAsk(startedAt start: Date) -> Bool {
    guard let mark, mark.since <= start else { return false }
    return mark.reading.canAskAgain && !mark.reading.isPrivate
  }

  /// Starts asking about the box; the keyboard then moves the cursor one on. False when asking is
  /// not worth it, and the words wait.
  public mutating func ask(startedAt start: Date) -> Bool {
    guard question == nil, mayAsk(startedAt: start) else { return false }
    question = Question()
    return true
  }

  /// Ends the asking. No report, or a key touched, the keyboard closed or the app left meanwhile,
  /// means hold. An answer from another box starts the time again there.
  public mutating func answered(at now: Date) -> FieldVerdict {
    let answer = question?.answer
    question = nil
    guard let answer, let asked = mark?.reading else { return .hold }
    if answer == asked { return .type }
    if Self.isOneLineDown(asked: asked, answer: answer) { return .stepBackThenType }
    start(answer, at: now)
    return .hold
  }

  /// The same box with the cursor one line break further on: everything before it is what was
  /// there, then the break. What follows is the next line's and was not there to compare. At the
  /// very start of a box any box would answer so, which is not enough to go by.
  private static func isOneLineDown(asked: FieldReading, answer: FieldReading) -> Bool {
    asked.field == answer.field && asked.keyboardType == answer.keyboardType
      && asked.returnKeyType == answer.returnKeyType && !answer.hasSelection && !answer.isPrivate
      && !asked.before.isEmpty && answer.before.last?.isNewline == true
      && answer.before.dropLast() == asked.before[...]
  }

  private mutating func start(_ reading: FieldReading, at now: Date) {
    forget()
    if isOnScreen && reading.field != nil { mark = (now, reading) }
  }

  private mutating func forget() {
    mark = nil
    question = nil
  }
}

/// How long to wait for iOS to answer. Its first report can be the keyboard's own guess and a later
/// one the truth, so go on once they have stopped, and never wait long: every outside dictation
/// waits here.
public struct AnswerWait: Sendable {
  /// A real answer can come well after the guess, so never go on sooner.
  private static let shortest = Duration.milliseconds(100)
  private static let quiet = Duration.milliseconds(50)
  private static let longest = Duration.milliseconds(500)

  private let asked: ContinuousClock.Instant
  private var lastReport: ContinuousClock.Instant?

  public init(asked: ContinuousClock.Instant) {
    self.asked = asked
  }

  public mutating func heard(at now: ContinuousClock.Instant) {
    lastReport = now
  }

  /// When to stop waiting, as things stand.
  public var ends: ContinuousClock.Instant {
    let latest = asked.advanced(by: Self.longest)
    guard let lastReport else { return latest }
    return min(
      max(asked.advanced(by: Self.shortest), lastReport.advanced(by: Self.quiet)), latest)
  }
}
