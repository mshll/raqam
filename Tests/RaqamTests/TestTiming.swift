import Foundation
@testable import Raqam

/// CPU time this thread spends in `body`, so other processes on a busy machine do not count.
/// WARNING: blind to `calculate` on a line over 128 characters, which runs on a thread of its own: use `calculationCPUTime`.
func threadCPUTime(_ body: () -> Void) -> Duration {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    body()
    return .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
}

/// CPU time of a line's calculation, which runs here on one thread with the engine's stack size for long lines.
func calculationCPUTime(_ expression: String, _ customization: EngineCustomization = .notepad) -> Duration {
    let engine = Engine(customization: customization)
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var elapsed = Duration.zero
    let thread = Thread {
        elapsed = threadCPUTime { _ = engine.pipeline(expression, VariableList(), customization.featureFlags.commentingOptions, .synchronous) }
        done.signal()
    }
    thread.stackSize = 64 << 20
    thread.start()
    done.wait()
    return elapsed
}
