import EnviousWisprCore

extension CustomDictionaryStore {
  /// The names and words the person added in the app. None when they cannot be read: a dictation
  /// goes on without them.
  public static func words(in appGroup: String) -> [CustomWordEntry] {
    (try? CustomDictionaryStore(appGroup: appGroup)?.readCleanupEntries()) ?? []
  }
}
