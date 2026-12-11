// SPDX-License-Identifier: Apache-2.0
// Test-only counters injected into an isolated source shadow; never linked by Liquid.
import Foundation
final class StructuralCounters: @unchecked Sendable {
 static let shared = StructuralCounters()
 private let lock = NSLock()
 private var counts: [String: Int] = [:]
 func add(_ key: String, _ amount: Int = 1) { lock.lock(); counts[key, default: 0] += amount; lock.unlock() }
 func reset() { lock.lock(); counts = [:]; lock.unlock() }
 func snapshot() -> [String: Int] { lock.lock(); defer { lock.unlock() }; return counts }
}
