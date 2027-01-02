import Testing

/// Serializes suites that inspect or evict process-wide `TextCleanup` dictionary/pack caches so
/// `TextCleanup.rest()` and lazy-load assertions never race across parallel suites.
@Suite("TextCleanup Shared Caches", .serialized)
struct TextCleanupSharedCacheTests {}
