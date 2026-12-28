import EnviousWisprDictation

/// One thing a report says beside the words. The names are those of the server's `row.js`.
public enum Fact: Codable, Equatable, Sendable {
  case flag(Bool)
  case number(Double)
  case text(String)

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer()
    if let flag = try? value.decode(Bool.self) {
      self = .flag(flag)
    } else if let number = try? value.decode(Double.self) {
      self = .number(number)
    } else {
      self = .text(try value.decode(String.self))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var value = encoder.singleValueContainer()
    switch self {
    case .flag(let flag): try value.encode(flag)
    case .number(let number): try value.encode(number)
    case .text(let text): try value.encode(text)
    }
  }
}

public typealias Facts = [String: Fact]

extension Facts {
  /// What could not be read is left out, never sent as 0.
  public mutating func add(_ name: String, _ value: String?) { self[name] = value.map(Fact.text) }
  public mutating func add(_ name: String, _ value: Bool?) { self[name] = value.map(Fact.flag) }
  public mutating func add(_ name: String, _ value: Double?) { self[name] = value.map(Fact.number) }
  public mutating func add(_ name: String, _ value: Int?) { add(name, value.map(Double.init)) }
  public mutating func add(megabytes name: String, _ bytes: Int?) {
    add(name, bytes.flatMap { $0 > 0 ? ($0 + (1 << 19)) >> 20 : nil })
  }
}

extension DictationReport {
  /// All of it but the words, by the names of the server's `row.js`.
  var facts: Facts {
    var facts = Facts()
    facts.add("result", ending.rawValue)
    facts.add("problem", problem)
    facts.add("on_clipboard", isOnClipboard)
    facts.add("language", language)
    facts.add("speech_engine", speechEngine)
    facts.add("seconds_recorded", secondsRecorded)
    facts.add("seconds_to_write", secondsToWrite)
    facts.add("seconds_to_polish", secondsToPolish)
    facts.add("characters_before", before?.count)
    facts.add("characters_after", after?.count)
    if let before, let after { facts.add("text_changed", before != after) }
    facts.add("polish_route", ending == .polishing ? nil : route.rawValue)
    facts.add("polish_skip", skip?.rawValue)
    facts.add("polish_ran", didRun)
    facts.add("polish_accepted", wasAccepted)
    facts.add("polish_fallback", fallbackReason)
    facts.add("polish_guard", guardTripped)
    facts.add("eg1_at_start", eg1AtStart?.state.rawValue)
    facts.add(megabytes: "eg1_at_start_free_mb", eg1AtStart?.bytesLeft)
    facts.add("eg1_at_polish", eg1AtPolish?.state.rawValue)
    facts.add(megabytes: "eg1_at_polish_free_mb", eg1AtPolish?.bytesLeft)
    switch eg1AtStart?.state {
    case .ready: facts.add("eg1_prepared", true)
    case .notReady: facts.add("eg1_prepared", false)
    default: break
    }
    return facts
  }
}
