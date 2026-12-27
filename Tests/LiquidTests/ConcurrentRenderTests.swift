// SPDX-License-Identifier: Apache-2.0
#if canImport(Dispatch)
import Dispatch
#endif
@_spi(LiquidTools) import Liquid
import Testing

/// `render` and its variants are marked `@concurrent` (#91): called from an actor, the
/// render and the application callbacks it starts run on the global concurrent
/// executor, not on the caller's executor. This holds today because the package does
/// not enable `NonisolatedNonsendingByDefault`; the attribute keeps it when that
/// becomes the default.
@Suite("Render entry points are @concurrent")
struct ConcurrentRenderTests {
    #if canImport(Dispatch)
    /// A serial executor backed by a dispatch queue that callbacks can recognize.
    final class QueueExecutor: SerialExecutor, @unchecked Sendable {
        static let key = DispatchSpecificKey<Bool>()
        let queue = DispatchQueue(label: "liquid.tests.caller")
        init() { queue.setSpecific(key: Self.key, value: true) }
        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            queue.async { job.runSynchronously(on: self.asUnownedSerialExecutor()) }
        }
        static var isCurrent: Bool { DispatchQueue.getSpecific(key: key) == true }
    }

    /// The caller: an actor whose jobs run on the recognizable queue.
    actor Caller {
        let executor = QueueExecutor()
        nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }
        let engine: LiquidEngine
        init(_ engine: LiquidEngine) { self.engine = engine }

        func renders() async throws -> [String] {
            precondition(QueueExecutor.isCurrent)
            let template = try LiquidTemplate("{{ x | where_am_i }}")
            var results = [
                try await engine.render(template, context: ["x": 1]),
                try await engine.render(template: "{{ x | where_am_i }}"),
                try await engine.renderWithDiagnostics(template).output,
                try await engine.renderWithMetrics(template).output,
                try await engine.renderReport(template).output,
            ]
            results.append(QueueExecutor.isCurrent ? "back on caller" : "lost caller")
            return results
        }
    }

    #endif

    @Test("Callbacks of a render started on an actor run off that actor's executor")
    func actorCaller() async throws {
        #if canImport(Dispatch)
        let engine = try LiquidEngine(filters: [
            LiquidFilter("where_am_i") { _, _, _ in .string(QueueExecutor.isCurrent ? "caller" : "pool") },
        ])
        let results = try await Caller(engine).renders()
        #expect(results == ["pool", "pool", "pool", "pool", "pool", "back on caller"])
        #else
        // WASI has no Dispatch for a recognizable caller executor; the render still completes.
        #expect(try await LiquidEngine().render(template: "{{ 1 }}") == "1")
        #endif
    }
}
