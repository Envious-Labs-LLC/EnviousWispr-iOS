import EnviousWisprCore
import Foundation
import Observation

/// The person's own keys, as the AI polish page keeps them.
public protocol PolishKeyKeeping: Sendable {
  func isSaved(for provider: CloudPolishProvider) async -> Bool
  func save(_ key: String, for provider: CloudPolishProvider) async throws
  func remove(for provider: CloudPolishProvider) async throws
}

extension PolishKeys: PolishKeyKeeping {}

/// What is saved now. Nothing here is a draft except the key being typed.
@MainActor @Observable public final class PolishSetup {
  @ObservationIgnored private let settings: PolishSettings?
  @ObservationIgnored private let keys: any PolishKeyKeeping
  /// Saves the company, or Off. It is the only thing here that leaves EG-1.
  @ObservationIgnored private let takeUp: @MainActor (CloudPolishProvider?) -> Void
  @ObservationIgnored private let couldNot: (save: String, remove: String)
  /// Says aloud what the page has just put up.
  @ObservationIgnored private let announce: @MainActor (String) -> Void

  /// The company saved: the one that polishes, or is remembered. Saved by `take`, never by reading
  /// it: opening the page changes nothing.
  public private(set) var saved: CloudPolishProvider?
  /// A company whose row was tapped and that is not saved, as it cannot polish yet.
  public private(set) var tapped: CloudPolishProvider?
  /// The company that the key and the model here are about.
  public var provider: CloudPolishProvider? { tapped ?? saved }
  public var model: CloudPolishModel? {
    didSet {
      guard let provider, model != oldValue else { return }
      settings?.choose(model, for: provider)
      answer = nil
    }
  }
  /// The model waiting for a yes, while the question is on screen.
  public private(set) var asking: CloudPolishModel?
  public var isAsking: Bool {
    get { asking != nil }
    set { if !newValue { asking = nil } }
  }
  private var isAllowed = false
  public var typedKey = ""
  /// Nil until the Keychain has answered.
  public private(set) var hasKey: Bool?
  public private(set) var isChangingKey = false
  public private(set) var keyProblem: String? {
    didSet { if let keyProblem { announce(keyProblem) } }
  }
  public private(set) var isTrying = false
  /// What came back from the trial, or why nothing did.
  public private(set) var answer: String? {
    didSet { if let answer { announce(answer) } }
  }

  /// The words are the app's: `couldNotSave` and `couldNotRemove` are shown under the key.
  public init(
    settings: PolishSettings?, keys: any PolishKeyKeeping,
    couldNotSave: String, couldNotRemove: String,
    takeUp: @escaping @MainActor (CloudPolishProvider?) -> Void,
    announce: @escaping @MainActor (String) -> Void = { _ in }
  ) {
    self.settings = settings
    self.keys = keys
    couldNot = (couldNotSave, couldNotRemove)
    self.takeUp = takeUp
    self.announce = announce
    saved = settings?.provider
    refresh()
  }

  public var isOn: Bool { hasKey == true && model != nil && isAllowed }

  /// A company, or Off. Off is saved at once. A company is saved only when it can polish, with a
  /// key, a model and a yes to what it is sent: until then what was chosen goes on, and refusing,
  /// or leaving halfway, changes nothing.
  public func pick(_ company: CloudPolishProvider?) {
    guard let company else { return take(nil) }
    // A company not open yet is taken up when the Keychain answers about its key.
    open(company)
    takeIfAble()
  }

  /// EG-1 was tapped, so no company's row stays open for it.
  public func close() { open(nil) }

  /// Removing EG-1 while it was on leaves AI polish off.
  public func reload() {
    let before = provider
    saved = settings?.provider
    if provider != before { refresh() }
  }

  /// Before the first words can go to a company, the person is asked.
  public func choose(_ picked: CloudPolishModel) {
    guard isAllowed else {
      asking = picked
      return
    }
    model = picked
    takeIfAble()
  }

  public func allowSending(with picked: CloudPolishModel) {
    settings?.allow(true, for: picked.provider)
    isAllowed = true
    model = picked
    takeIfAble()
  }

  private func open(_ company: CloudPolishProvider?) {
    let before = provider
    tapped = company
    if provider != before { refresh() }
  }

  /// Takes up the company tapped, if it can polish. At once, as the page then says it is on, and
  /// the app may be closed the next moment.
  private func takeIfAble() {
    guard let company = tapped, isOn else { return }
    take(company)
  }

  /// Saves the choice. It leaves EG-1.
  private func take(_ company: CloudPolishProvider?) {
    let before = provider
    takeUp(company)
    saved = company
    tapped = nil
    if provider != before { refresh() }
  }

  /// A model chosen in an older version stays on offer.
  public var models: [CloudPolishModel] {
    guard let provider else { return [] }
    let choices = CloudPolishModel.choices(for: provider)
    guard let model, !choices.contains(where: { $0.id == model.id }) else { return choices }
    return choices + [model]
  }

  public func saveKey() async {
    guard let provider, !typedKey.allSatisfy(\.isWhitespace) else { return }
    let key = typedKey
    await changeKey(of: provider, to: true, orSay: couldNot.save) {
      try await keys.save(key, for: provider)
    }
  }

  /// Polish without a key would only fail, so its model goes as well.
  public func removeKey() async {
    guard let provider else { return }
    await changeKey(of: provider, to: false, orSay: couldNot.remove) {
      try await keys.remove(for: provider)
      settings?.choose(nil, for: provider)
    }
  }

  /// Another company may be chosen before the Keychain answers. The answer is not about that one.
  private func changeKey(
    of changed: CloudPolishProvider, to isSaved: Bool, orSay problem: String,
    _ change: () async throws -> Void
  ) async {
    guard !isChangingKey else { return }
    isChangingKey = true
    defer { isChangingKey = false }
    do {
      try await change()
      if changed == provider { show(hasKey: isSaved) }
    } catch {
      if changed == provider { keyProblem = problem }
    }
  }

  /// `trial` polishes a sample with the model, and says what came back or why nothing did.
  public func tryIt(_ trial: (CloudPolishModel) async -> String?) async {
    guard let model else { return }
    isTrying = true
    answer = nil
    let result = await trial(model)
    isTrying = false
    guard model == self.model else { return }
    answer = result
  }

  private func refresh() {
    show(hasKey: nil)
    guard let provider else { return }
    Task {
      let isSaved = await keys.isSaved(for: provider)
      if provider == self.provider, hasKey == nil {
        hasKey = isSaved
        takeIfAble()
      }
    }
  }

  private func show(hasKey: Bool?) {
    typedKey = ""
    keyProblem = nil
    answer = nil
    asking = nil
    self.hasKey = hasKey
    isAllowed = provider.map { settings?.isAllowed($0) == true } ?? false
    model = provider.flatMap { settings?.model(for: $0) }
  }
}
