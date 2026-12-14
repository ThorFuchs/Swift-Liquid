// SPDX-License-Identifier: Apache-2.0
import Foundation
import Testing

private enum FixtureCacheControlError: Error { case expectedFailure, unexpectedLoader }

private final class FixtureCacheControlCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    func read() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

@Suite(.liquidTimeLimit(.minutes(1)))
struct SuccessfulFixtureCacheTests {
    @Test func concurrentCallersPublishOnlyOneSuccessfulLoad() async throws {
        let cache = SuccessfulFixtureCache<Int>()
        let count = FixtureCacheControlCounter()
        let results = try await withThrowingTaskGroup(of: Int.self, returning: [Int].self) { group in
            for _ in 0..<128 {
                group.addTask { try cache.value { count.next() } }
            }
            var values: [Int] = []
            for try await value in group { values.append(value) }
            return values
        }
        #expect(results.count == 128)
        #expect(Set(results) == [1])
        #expect(count.read() == 1)
    }

    @Test func failuresAreRetriedAndWarmHitsDoNotLoad() throws {
        let cache = SuccessfulFixtureCache<Int>()
        #expect(throws: FixtureCacheControlError.expectedFailure) {
            try cache.value { throw FixtureCacheControlError.expectedFailure }
        }
        #expect(try cache.value { 7 } == 7)
        #expect(try cache.value { throw FixtureCacheControlError.unexpectedLoader } == 7)
    }

    @Test func cancellationBeforeLoadingDoesNotPoisonCache() async throws {
        let cache = SuccessfulFixtureCache<Int>()
        let calls = FixtureCacheControlCounter()
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try cache.value { calls.next() }
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(calls.read() == 0)
        #expect(try cache.value { 11 } == 11)
    }

    @Test func cancellationBeforePublicationDoesNotPoisonCache() async throws {
        let cache = SuccessfulFixtureCache<Int>()
        let cancelled = Task {
            try cache.value {
                withUnsafeCurrentTask { $0?.cancel() }
                return 99
            }
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(try cache.value { 13 } == 13)
    }

    @Test func cancellationOnWarmHitRetainsPublishedSuccess() async throws {
        let cache = SuccessfulFixtureCache<Int>()
        let calls = FixtureCacheControlCounter()
        #expect(try cache.value { calls.next() } == 1)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try cache.value { throw FixtureCacheControlError.unexpectedLoader }
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(try cache.value { throw FixtureCacheControlError.unexpectedLoader } == 1)
        #expect(calls.read() == 1)
    }

    @Test func optionalNilIsASuccessfulCachedValue() throws {
        let cache = SuccessfulFixtureCache<Int?>()
        #expect(try cache.value { nil } == nil)
        #expect(try cache.value { throw FixtureCacheControlError.unexpectedLoader } == nil)
    }
}
