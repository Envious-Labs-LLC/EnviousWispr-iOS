@preconcurrency import Contacts
import EnviousWisprCore
import Foundation
import Observation

struct ContactSyncRecord: Equatable, Hashable, Sendable {
  let identifier: String
  let nameRecord: ContactNameRecord
}

enum ContactsSyncAuthorization: Equatable, Sendable {
  case notDetermined
  case authorized
  case limited
  case denied
  case restricted

  var canReadContacts: Bool {
    self == .authorized || self == .limited
  }

  var isBlocked: Bool {
    self == .denied || self == .restricted
  }
}

struct ContactsLaunchSyncResult: Equatable, Sendable {
  let addedWords: Int
  let newContactCount: Int
}

/// Coordinates opt-in incremental Contacts sync on foreground activation without blocking `@MainActor`.
@MainActor @Observable final class ContactsLaunchSyncCoordinator {
  static let shared = ContactsLaunchSyncCoordinator()

  private(set) var isEnabled: Bool
  private(set) var syncedWordCount: Int
  private(set) var lastSyncedAt: Date?
  private(set) var authorization: ContactsSyncAuthorization
  private(set) var isSyncing = false
  private(set) var problem: String?

  @ObservationIgnored private let settingsStore: ContactsSyncSettingsStore?
  @ObservationIgnored private let stateStore: ContactsSyncStateStore?
  @ObservationIgnored private let dictionaryStore: CustomDictionaryStore?
  @ObservationIgnored private let now: @Sendable () -> Date
  @ObservationIgnored private var inFlightSync: Task<ContactsLaunchSyncResult?, Never>?
  @ObservationIgnored private static var didApplySimulatorReset = false

  init(
    settingsStore: ContactsSyncSettingsStore? = ContactsSyncSettingsStore(appGroup: appGroup),
    stateStore: ContactsSyncStateStore? = ContactsSyncStateStore.appPrivate(),
    dictionaryStore: CustomDictionaryStore? = CustomDictionaryStore(appGroup: appGroup),
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.settingsStore = settingsStore
    self.stateStore = stateStore
    self.dictionaryStore = dictionaryStore
    self.now = now

    #if targetEnvironment(simulator)
      Self.applySimulatorResetIfNeeded(
        settingsStore: settingsStore,
        stateStore: stateStore,
        dictionaryStore: dictionaryStore
      )
    #endif

    self.isEnabled = settingsStore?.read().isEnabled ?? false
    let state = (try? stateStore?.read()) ?? ContactsSyncState()
    self.syncedWordCount = state.syncedWordIDs.count
    self.lastSyncedAt = state.lastSyncedAt
    self.authorization = Self.currentAuthorization()
  }

  func refresh() {
    isEnabled = settingsStore?.read().isEnabled ?? false
    if let state = try? stateStore?.read() {
      syncedWordCount = state.syncedWordIDs.count
      lastSyncedAt = state.lastSyncedAt
    } else {
      syncedWordCount = 0
      lastSyncedAt = nil
    }
    authorization = Self.currentAuthorization()
  }

  /// Runs an incremental sync only when the user has opted in (`isEnabled == true`) AND
  /// Contacts permission is already `.authorized` or `.limited`. Never prompts on launch.
  @discardableResult
  func syncIfOptedInAndAuthorized() async -> ContactsLaunchSyncResult? {
    if let inFlightSync {
      return await inFlightSync.value
    }

    let enabled = settingsStore?.read().isEnabled ?? false
    isEnabled = enabled
    guard enabled else { return nil }

    let auth = Self.currentAuthorization()
    authorization = auth
    guard auth.canReadContacts else { return nil }

    return await performIncrementalSync()
  }

  /// Toggles Contacts launch sync on or off. When turning on, requests permission if undetermined
  /// and runs an initial sync immediately on grant.
  func setEnabled(_ enabled: Bool) async {
    problem = nil
    if let inFlightSync {
      _ = await inFlightSync.value
    }

    guard enabled else {
      do {
        try settingsStore?.write(ContactsSyncSettings(isEnabled: false))
        isEnabled = false
      } catch {
        problem = String(localized: "Could not save. Try again.")
      }
      return
    }

    var auth = Self.currentAuthorization()
    if auth == .notDetermined {
      auth = await Self.requestAuthorization()
    }
    authorization = auth

    guard auth.canReadContacts else {
      _ = try? settingsStore?.write(ContactsSyncSettings(isEnabled: false))
      isEnabled = false
      return
    }

    do {
      try settingsStore?.write(ContactsSyncSettings(isEnabled: true))
      isEnabled = true
    } catch {
      problem = String(localized: "Could not save. Try again.")
      return
    }

    await performIncrementalSync()
  }

  /// Removes dictionary words created by Contacts sync, clears sync state, and turns sync off
  /// so removed names are not re-imported on the next launch.
  @discardableResult
  func removeSyncedNames() async -> Bool {
    problem = nil
    if let inFlightSync {
      _ = await inFlightSync.value
    }

    let stateStore = self.stateStore
    let dictionaryStore = self.dictionaryStore
    let settingsStore = self.settingsStore

    do {
      let removedCount = try await Task.detached(priority: .utility) {
        let state = try stateStore?.read() ?? ContactsSyncState()
        let wordIDs = Set(state.syncedWordIDs)
        let removed =
          wordIDs.isEmpty ? 0 : (try dictionaryStore?.removeMany(ids: wordIDs) ?? 0)
        try stateStore?.clear()
        try settingsStore?.write(ContactsSyncSettings(isEnabled: false))
        return removed
      }.value

      isEnabled = false
      syncedWordCount = 0
      lastSyncedAt = nil
      if removedCount > 0 {
        Announcement.keyboardChanged.post()
      }
      return true
    } catch {
      problem = String(localized: "Could not remove synced names. Try again.")
      return false
    }
  }

  // MARK: - Private Sync Execution

  @discardableResult
  private func performIncrementalSync() async -> ContactsLaunchSyncResult? {
    if let inFlightSync {
      return await inFlightSync.value
    }

    guard let stateStore, let dictionaryStore else {
      return nil
    }

    isSyncing = true
    problem = nil
    let now = self.now

    let task = Task<ContactsLaunchSyncResult?, Never> { [weak self] in
      do {
        let fetchedContacts = try await Self.fetchContactsOffMainActor()
        let outcome = try await Task.detached(priority: .utility) {
          () -> (state: ContactsSyncState, result: ContactsLaunchSyncResult) in
          let state = try stateStore.read()
          let seenIdentifiers = Set(state.syncedContactIDs)
          let newContacts = fetchedContacts.filter {
            !$0.identifier.isEmpty && !seenIdentifiers.contains($0.identifier)
          }

          guard !newContacts.isEmpty else {
            return (
              state: state,
              result: ContactsLaunchSyncResult(addedWords: 0, newContactCount: 0)
            )
          }

          let existingRecords = try dictionaryStore.readRecords()
          let extracted = ContactNameExtractor.extractWords(
            from: newContacts.map(\.nameRecord),
            existing: existingRecords
          )

          let importOutcome = try dictionaryStore.importRecordsReturningIDs(extracted.toAdd)
          let updatedState = try stateStore.recordSync(
            contactIDs: newContacts.map(\.identifier),
            wordIDs: importOutcome.createdWordIDs,
            syncedAt: now()
          )
          return (
            state: updatedState,
            result: ContactsLaunchSyncResult(
              addedWords: importOutcome.added,
              newContactCount: newContacts.count
            )
          )
        }.value

        guard let self else { return outcome.result }
        self.syncedWordCount = outcome.state.syncedWordIDs.count
        self.lastSyncedAt = outcome.state.lastSyncedAt
        self.isSyncing = false
        self.inFlightSync = nil
        if outcome.result.addedWords > 0 {
          Announcement.keyboardChanged.post()
        }
        return outcome.result
      } catch {
        guard let self else { return nil }
        self.isSyncing = false
        self.inFlightSync = nil
        self.problem = String(localized: "Could not sync contacts. Try again.")
        return nil
      }
    }

    inFlightSync = task
    return await task.value
  }

  // MARK: - Contacts Framework Access (Off MainActor)

  nonisolated private static func currentAuthorization() -> ContactsSyncAuthorization {
    #if targetEnvironment(simulator)
      if let override = simulatorAuthorizationOverride() {
        return override
      }
    #endif
    return mapAuthorizationStatus(CNContactStore.authorizationStatus(for: .contacts))
  }

  nonisolated private static func requestAuthorization() async -> ContactsSyncAuthorization {
    #if targetEnvironment(simulator)
      if let override = simulatorAuthorizationOverride(), override != .notDetermined {
        return override
      }
    #endif
    return await Task.detached(priority: .utility) {
      let store = CNContactStore()
      _ = try? await store.requestAccess(for: .contacts)
      return mapAuthorizationStatus(CNContactStore.authorizationStatus(for: .contacts))
    }.value
  }

  nonisolated private static func fetchContactsOffMainActor() async throws -> [ContactSyncRecord] {
    #if targetEnvironment(simulator)
      if let fixture = UserDefaults.standard.string(forKey: "simulatorContactNames") {
        return simulatorContacts(from: fixture)
      }
      if simulatorAuthorizationOverride() != nil {
        return []
      }
    #endif
    return try await Task.detached(priority: .utility) {
      let store = CNContactStore()
      let keysToFetch: [CNKeyDescriptor] = [
        CNContactIdentifierKey as CNKeyDescriptor,
        CNContactGivenNameKey as CNKeyDescriptor,
        CNContactFamilyNameKey as CNKeyDescriptor,
        CNContactNicknameKey as CNKeyDescriptor,
      ]
      let request = CNContactFetchRequest(keysToFetch: keysToFetch)
      var records: [ContactSyncRecord] = []
      try store.enumerateContacts(with: request) { contact, _ in
        records.append(
          ContactSyncRecord(
            identifier: contact.identifier,
            nameRecord: ContactNameRecord(
              givenName: contact.givenName,
              familyName: contact.familyName,
              nickname: contact.nickname
            )
          )
        )
      }
      return records
    }.value
  }

  nonisolated private static func mapAuthorizationStatus(
    _ status: CNAuthorizationStatus
  ) -> ContactsSyncAuthorization {
    switch status {
    case .notDetermined: .notDetermined
    case .restricted: .restricted
    case .denied: .denied
    case .authorized: .authorized
    case .limited: .limited
    @unknown default: .denied
    }
  }

  // MARK: - Simulator Hooks

  #if targetEnvironment(simulator)
    private static func applySimulatorResetIfNeeded(
      settingsStore: ContactsSyncSettingsStore?,
      stateStore: ContactsSyncStateStore?,
      dictionaryStore: CustomDictionaryStore?
    ) {
      guard !didApplySimulatorReset else { return }
      guard UserDefaults.standard.bool(forKey: "simulatorResetContactsSync") else { return }
      didApplySimulatorReset = true

      if let state = try? stateStore?.read(), !state.syncedWordIDs.isEmpty {
        _ = try? dictionaryStore?.removeMany(ids: Set(state.syncedWordIDs))
      }
      try? stateStore?.clear()
      try? settingsStore?.write(ContactsSyncSettings(isEnabled: false))
    }

    nonisolated private static func simulatorAuthorizationOverride() -> ContactsSyncAuthorization? {
      guard let raw = UserDefaults.standard.string(forKey: "simulatorContactsSyncAuth") else {
        return nil
      }
      switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      case "authorized": return .authorized
      case "limited": return .limited
      case "denied": return .denied
      case "restricted": return .restricted
      case "notdetermined": return .notDetermined
      default: return nil
      }
    }

    nonisolated static func simulatorContacts(from raw: String) -> [ContactSyncRecord] {
      let separatorCharacters =
        raw.contains(";") || raw.contains("\n")
        ? CharacterSet(charactersIn: ";\n\r")
        : CharacterSet(charactersIn: ",")
      return raw.components(separatedBy: separatorCharacters).compactMap { entry in
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let identifier = "sim-\(trimmed.lowercased())"
        if trimmed.contains("|") {
          let parts = trimmed.components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
          }
          return ContactSyncRecord(
            identifier: identifier,
            nameRecord: ContactNameRecord(
              givenName: parts.first ?? "",
              familyName: parts.count > 1 ? parts[1] : "",
              nickname: parts.count > 2 ? parts[2] : ""
            )
          )
        }
        return ContactSyncRecord(
          identifier: identifier,
          nameRecord: ContactNameRecord(givenName: trimmed)
        )
      }
    }
  #endif
}
