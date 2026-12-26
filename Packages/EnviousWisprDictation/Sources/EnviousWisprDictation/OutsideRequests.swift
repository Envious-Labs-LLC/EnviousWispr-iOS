import Foundation

/// What one side asks of the dictation the other records: the keyboard of the app's, the app of the
/// keyboard's. A message between them carries nothing, and one for a suspended process arrives late,
/// so the request waits in the settings both share. Only the recorder of the dictation it names takes
/// it, and only while it is fresh. It holds no words.
public struct OutsideRequests {
  public enum Action: String, Codable, Sendable {
    case finish
    case cancel
  }

  /// Each side has its own slot, so neither takes away what was asked of the other.
  public enum Recipient: String, Sendable {
    case app
    case keyboard
  }

  private struct Request: Codable {
    let id: UUID
    let action: Action
    let sentAt: Date
  }

  /// An older one could end a dictation the person has not asked about.
  public static let lifetime: TimeInterval = 2

  private let defaults: UserDefaults
  private let key: String

  public init(defaults: UserDefaults, to recipient: Recipient) {
    self.defaults = defaults
    key = "dictation.request.\(recipient.rawValue)"
  }

  public func send(_ action: Action, to id: UUID, at now: Date = Date()) {
    let request = Request(id: id, action: action, sentAt: now)
    defaults.set(try? JSONEncoder().encode(request), forKey: key)
  }

  /// What was asked of the dictation `id`, once. Nil when nothing was, or too long ago.
  public func take(for id: UUID, at now: Date = Date()) -> Action? {
    guard let request = waiting, request.id == id else { return nil }
    defaults.removeObject(forKey: key)
    return now.timeIntervalSince(request.sentAt) < Self.lifetime ? request.action : nil
  }

  /// Whether nobody has taken what was asked of `id`.
  public func isWaiting(for id: UUID) -> Bool { waiting?.id == id }

  private var waiting: Request? {
    defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Request.self, from: $0) }
  }
}
