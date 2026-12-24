import Foundation

/// Counts calls into host code: the rate and inflation providers and custom functions. A sheet line whose evaluation made one can answer
/// differently with the same inputs, so dependency rounds never reuse its answer. Calls from other threads count too, which only costs a
/// reuse.
///
/// Whoever implements places lookups, weather or `backgroundHandler` must call `note()` on every call into host code, or a sheet round will
/// reuse a stale answer.
enum HostCalls {
    private static let counter = Mutex(0)

    static var count: Int { counter.withLock { $0 } }

    static func note() {
        counter.withLock { $0 += 1 }
    }
}
