import Foundation

/// A thread with a 64 MB stack for long or deeply nested expressions: a cooperative or dispatch thread has 512 KB. A finished one waits a few seconds
/// for the next expression, because starting a thread costs more than handing work to a waiting one.
final class LargeStackThread: Thread, @unchecked Sendable {
    private static let idle = Mutex<[LargeStackThread]>([])
    private static let idleSeconds = 5.0

    private typealias Job = (body: @Sendable () -> Void, completion: @Sendable () -> Void)

    private let ready = DispatchSemaphore(value: 0)
    private var job: Job?

    /// `completion` runs on the same thread after `body`, when the thread can already take the next expression.
    static func run(_ body: @escaping @Sendable () -> Void, completion: @escaping @Sendable () -> Void) {
        let waiting = idle.withLock { $0.popLast() }
        let thread = waiting ?? LargeStackThread()
        thread.job = (body, completion)
        thread.ready.signal()
        guard waiting == nil else { return }
        thread.stackSize = 64 << 20
        thread.start()
    }

    override func main() {
        while let job = nextJob() {
            autoreleasepool(invoking: job.body)
            Self.idle.withLock { $0.append(self) }
            job.completion()
        }
    }

    /// Nil once no work came in time. Work given at the moment the wait ended has taken the thread out of `idle` and is about to signal.
    private func nextJob() -> Job? {
        if ready.wait(timeout: .now() + Self.idleSeconds) == .timedOut {
            let isUnused = Self.idle.withLock { idle in
                guard let index = idle.firstIndex(where: { $0 === self }) else { return false }
                idle.remove(at: index)
                return true
            }
            if isUnused { return nil }
            ready.wait()
        }
        defer { job = nil }
        return job
    }
}
