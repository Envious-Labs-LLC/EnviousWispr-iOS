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

/// What to do with the cursor once iOS has answered as a dictation begins.
public enum StartVerdict: Equatable, Sendable {
  /// Nothing: the answer is kept for the words, or there is none to keep.
  case done
  /// Asking moved the cursor onto the next line. Move it one back, which asks once more.
  case stepBackAndAsk
  /// Asking moved the cursor into the text. Move it one back; the words will wait.
  case stepBack
}

/// Whether the words of a dictation started outside the keyboard may type themselves: the keyboard
/// has been on screen in one field, with nothing touched, since before the dictation began, iOS
/// answered about that field as it began, and answers the same when the words come. Both readings
/// are iOS's own: what the keyboard last heard may be old, as a web page reports neither our typing
/// nor another of its boxes being touched. Anything unknown counts as no. Not for the keyboard's own
/// dictation: asking would drop a web page selection, which the keyboard cannot see.
public struct FieldWatch: Sendable {
  private var isOnScreen = false
  private var mark: Mark?
  /// Set from asking iOS about the box until its answer is taken.
  private var question: Question?

  private struct Mark {
    let since: Date
    var reading: FieldReading
    /// The dictation iOS answered about as it began: `reading` is that answer.
    var confirmed: Date?
  }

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

  /// Our own Undo has ended. Its tap was the touch, so after a whole Undo the mark keeps that time
  /// and takes the text as it is now: a dictation that began while it deleted is not held back.
  /// Stopped short, the person may have moved the cursor, so the time starts again, as it does in
  /// another box. A mark lost since the tap stays lost.
  public mutating func tookBack(_ reading: FieldReading, isDone: Bool, at now: Date) {
    guard let marked = mark else { return }
    guard isDone, marked.reading.field == reading.field else { return start(reading, at: now) }
    mark = Mark(since: marked.since, reading: reading)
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
    // New text is not what iOS answered about.
    mark = Mark(
      since: marked.since, reading: reading,
      confirmed: reading == marked.reading ? marked.confirmed : nil)
  }

  /// Whether this keyboard has watched one field, untouched, since before `start`.
  public func isWatching(since start: Date) -> Bool {
    mark.map { $0.since <= start } ?? false
  }

  /// Starts asking about the box as the dictation that began at `start` does; the keyboard then
  /// moves the cursor one on. False when this keyboard has not watched one field since before it,
  /// when asking there is not harmless, or when iOS has already answered.
  public mutating func askAtStart(of start: Date) -> Bool {
    guard question == nil, isWatching(since: start), let mark, mark.confirmed != start,
      mark.reading.canAskAgain, !mark.reading.isPrivate
    else { return false }
    question = Question()
    return true
  }

  /// Ends the asking at the start. The answer is what the words are later held against, wherever it
  /// leaves the cursor at the end of the text it was asked about.
  public mutating func answeredAtStart(of start: Date) -> StartVerdict {
    let answer = question?.answer
    question = nil
    guard let answer, let marked = mark else { return .done }
    if Self.isOneLineDown(asked: marked.reading, answer: answer) { return .stepBackAndAsk }
    if !answer.after.isEmpty { return .stepBack }
    mark = Mark(
      since: marked.since, reading: answer,
      confirmed: answer.canAskAgain && !answer.isPrivate ? start : nil)
    return .done
  }

  /// Whether it is worth asking iOS about the box, for words of a dictation that began at `start`:
  /// it answered as the dictation began, and nothing has happened since.
  public func mayAsk(startedAt start: Date) -> Bool {
    mark?.confirmed == start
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
    if isOnScreen && reading.field != nil { mark = Mark(since: now, reading: reading) }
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
