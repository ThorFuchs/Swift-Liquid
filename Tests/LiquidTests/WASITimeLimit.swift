// SPDX-License-Identifier: Apache-2.0
import Testing

// Swift 6.4.2's WASI executor blocks its only thread while any `Task.sleep` is pending, so a
// `.timeLimit` timer task delays the test body until the limit has expired, and every limited
// test fails. Tests therefore use `.liquidTimeLimit`: Swift Testing's `.timeLimit` everywhere
// except WASI, where it is a no-op and the qualification lane's process timeout bounds the run.
#if os(WASI)
extension Trait where Self == ConditionTrait {
    static func liquidTimeLimit(_ limit: TimeLimitTrait.Duration) -> Self {
        .enabled(if: true, "Time limits are not enforceable on the WASI cooperative executor")
    }
}
#else
extension Trait where Self == TimeLimitTrait {
    static func liquidTimeLimit(_ limit: TimeLimitTrait.Duration) -> Self { .timeLimit(limit) }
}
#endif
