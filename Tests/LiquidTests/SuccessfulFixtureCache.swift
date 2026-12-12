// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Test-only, synchronous single-flight memoization of immutable fixture values.
/// The loader must not suspend, reenter this cache, or perform arbitrary callbacks.
/// All access to `cached` is protected by `lock`; returned values are Sendable.
/// Failures, including cancellation during loading, never populate the cache.
final class SuccessfulFixtureCache<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: Value?

    func value(_ load: () throws -> Value) throws -> Value {
        try Task.checkCancellation()
        lock.lock()
        defer { lock.unlock() }
        try Task.checkCancellation()
        if let cached { return cached }
        let loaded = try load()
        try Task.checkCancellation()
        cached = loaded
        return loaded
    }
}
