import ActivityKit
import Foundation

/// The one Live Activity that says the app is dictating.
@MainActor final class DictationIndicator {
  private typealias State = DictationActivity.ContentState

  /// The person took it off the screen, or turned Live Activities off.
  var onRemoved: (() -> Void)?
  var isShowing: Bool { id != nil }

  /// The one on screen.
  private var id: String?
  /// The one left saying how the last dictation ended.
  private var finished: String?
  /// Changes reach the Lock Screen in the order they happened.
  private var changes: Task<Void, Never>?

  /// With `alert`, the person's attention is asked for.
  func show(_ state: DictationActivity.ContentState, alert: String? = nil) {
    // Out of date once no dictation can still be going on: iOS closed the app.
    let content = ActivityContent(
      state: state, staleDate: .now + DictationActivity.longest + 60)
    if let id {
      inOrder { await Self.update(id, with: content, alert: alert) }
    } else {
      clear()
      id = try? Activity.request(attributes: DictationActivity(), content: content).id
      if let id { watch(id) }
    }
  }

  private func watch(_ id: String) {
    Task { [weak self] in
      await Self.waitUntilRemoved(id)
      guard let self, self.id == id else { return }
      self.id = nil
      onRemoved?()
    }
  }

  /// Leaves the last word on screen for a moment.
  func finish(with state: DictationActivity.ContentState) async {
    guard let id else { return }
    self.id = nil
    finished = id
    let content = ActivityContent(state: state, staleDate: nil)
    inOrder { await Self.update(id, with: content) }
    await changes?.value
    // The Dynamic Island shows nothing of an activity that has ended.
    try? await Task.sleep(for: .seconds(4))
    await Self.end(id, with: content, dismissal: .after(.now + 10))
  }

  /// The keyboard has typed the words. A card that still says how to get them would have them
  /// pasted twice.
  func wordsAreIn() {
    guard let id = finished else { return }
    finished = nil
    inOrder { await Self.end(id) }
  }

  func clear() {
    id = nil
    let old = Activity<DictationActivity>.activities.map(\.id)
    guard !old.isEmpty else { return }
    inOrder {
      for id in old { await Self.end(id) }
    }
  }

  func clearNow() async {
    clear()
    await changes?.value
  }

  // An `Activity` may not cross from one thread to another, but its id may.

  private nonisolated static func waitUntilRemoved(_ id: String) async {
    for activity in Activity<DictationActivity>.activities where activity.id == id {
      _ = await activity.activityStateUpdates.first { $0 == .dismissed || $0 == .ended }
    }
  }

  private nonisolated static func update(
    _ id: String, with content: ActivityContent<DictationActivity.ContentState>,
    alert: String? = nil
  ) async {
    // Silent, so the alert only vibrates: a sound would go into the recording.
    let configuration = alert.map {
      AlertConfiguration(title: "\($0)", body: "", sound: .named("silence.caf"))
    }
    for activity in Activity<DictationActivity>.activities where activity.id == id {
      await activity.update(content, alertConfiguration: configuration)
    }
  }

  private nonisolated static func end(
    _ id: String, with content: ActivityContent<DictationActivity.ContentState>? = nil,
    dismissal: ActivityUIDismissalPolicy = .immediate
  ) async {
    for activity in Activity<DictationActivity>.activities where activity.id == id {
      await activity.end(content, dismissalPolicy: dismissal)
    }
  }

  private func inOrder(_ change: @escaping @Sendable () async -> Void) {
    changes = Task { [changes] in
      await changes?.value
      await change()
    }
  }
}
