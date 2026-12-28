#if TESTER
  import EnviousWisprCore
  import Foundation

  /// What one dictation became, for a tester build. An App Store build has none of this.
  public struct DictationReport: Codable, Equatable, Sendable {
    public enum Ending: String, Codable, Sendable {
      case failed, cancelled
      /// In the field.
      case typed
      /// No field took the words, so they are offered later.
      case waiting
      /// Not an ending: the words before a model on this iPhone may load. The report of the ending
      /// has the same id. Without one, nobody knows how the dictation went on.
      case polishing
    }

    /// Who the words were given to.
    public enum Route: String, Codable, Sendable { case none, eg1, ownKey }

    /// Why words that something was to polish were given to nobody.
    public enum Skip: String, Codable, Sendable {
      case tooShort, onlySnippets, gaveUp, draftNotSaved, choiceChanged
    }

    /// Another try with the same recording is another report.
    public let id: UUID
    public var ending = Ending.failed
    public var problem: String?
    public var isOnClipboard: Bool?
    public let startedAt: Date
    public var endedAt: Date
    public var language: String
    /// Which of Apple's engines wrote it.
    public var speechEngine: String?
    public var secondsRecorded: Double?
    public var secondsToWrite: Double?
    public var secondsToPolish: Double?

    /// What the engine heard, what the cleanup made of it, and what was offered to the field.
    public var heard: String?
    public var before: String?
    public var after: String?

    /// What EG-1 found as the dictation began, and as it was asked to polish.
    public var eg1AtStart: OnDeviceLook?
    public var eg1AtPolish: OnDeviceLook?
    public var route = Route.none
    public var skip: Skip?
    /// Missing when nobody can say.
    public var didRun: Bool?
    public var wasAccepted: Bool?
    public var fallbackReason: String?
    /// The check that turned an answer, or a part of one, down.
    public var guardTripped: String?

    init(startedAt: Date, language: String) {
      id = UUID()
      self.startedAt = startedAt
      endedAt = startedAt
      self.language = language
    }

    mutating func note(_ answer: CloudPolishResult, accepted: Bool, reason: String?) {
      wasAccepted = accepted
      fallbackReason = reason
      guardTripped = answer.didPolish && !accepted ? "snippets" : answer.guardTripped
      if answer.didPolish || answer.fallbackReason == .outputRejected {
        didRun = true
      } else if let eg1AtPolish, eg1AtPolish.state != .ready {
        didRun = false
      }
    }
  }

  /// Whether EG-1 could polish in this process, and what iOS still allowed the process then.
  public struct OnDeviceLook: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
      case ready
      /// Not chosen, or chosen and not ready yet.
      case off, waiting
      case noRoom
      /// iOS closed the keyboard at it twice with this build.
      case stoppedHere
      /// The app has not made it ready.
      case notReady
      /// The dictation was given up before the model was loaded.
      case cancelled
      /// No mark could be written, or another polish holds it.
      case held
    }

    public let state: State
    public let bytesLeft: Int

    public init(state: State, bytesLeft: Int) {
      self.state = state
      self.bytesLeft = bytesLeft
    }
  }
#endif
