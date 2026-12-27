// SPDX-License-Identifier: Apache-2.0

/// Receives rendered output in order, instead of one returned `String`.
///
/// Pass a sink to ``LiquidEngine/renderReport(_:context:options:into:)``. The
/// engine calls ``write(_:)`` with consecutive pieces of valid UTF-8; together
/// they are exactly the bytes the same render would have returned.
///
/// **When a render fails after writing.** The sink may already hold the start
/// of the output. The engine does not take bytes back: a
/// ``LiquidOperationFailure`` reports how many bytes reached the sink in
/// ``LiquidOperationFailure/bytesWritten``; cancellation and errors thrown by
/// application callbacks or by the sink itself propagate unchanged. A host that
/// forwards bytes directly to a client must be able to abandon a response that
/// has already started, for example by closing the connection, or should buffer
/// until the render returns. With `.recover`, recoverable errors write their
/// error text and rendering continues, as without a sink.
///
/// In 4.1 the engine writes once per top-level node of the root template
/// (text, output or tag) and the rest when rendering ends; finer streaming from
/// inside loops and partials can follow without changing this contract.
public protocol LiquidOutputSink: Sendable {
    /// Appends the next piece of output.
    /// - Parameter chunk: Consecutive, nonempty, valid UTF-8 output.
    /// - Throws: Any error, which stops the render and propagates unchanged.
    nonisolated(nonsending) func write(_ chunk: Substring) async throws
}

/// A sink that collects the output in memory, for tests and as a reference.
public actor LiquidStringSink: LiquidOutputSink {
    /// Everything written so far.
    public private(set) var output = ""

    /// Creates an empty sink.
    public init() {}

    /// Appends the next piece of output.
    /// - Parameter chunk: Consecutive, nonempty, valid UTF-8 output.
    public func write(_ chunk: Substring) async throws {
        output.append(contentsOf: chunk)
    }
}

/// Optional observers of one report render; empty means the plain fast path.
internal struct RenderObservers {
    var origins: LiquidOriginRecording?
    var sink: (any LiquidOutputSink)?
    var reads: LiquidReadRecording?
    var parts: LiquidPartRecording? = nil

    var isEmpty: Bool { origins == nil && sink == nil && reads == nil && parts == nil }
    /// nil when nothing observes, so plain report renders keep the fast path.
    var active: RenderObservers? { isEmpty ? nil : self }
}

/// Writes root-level pieces to the sink and counts the bytes that reached it.
internal final class SinkWriter {
    let sink: any LiquidOutputSink
    private(set) var written = 0
    /// Armed for the root template's own node list only.
    var rootArmed = false

    init(_ sink: any LiquidOutputSink) { self.sink = sink }

    func write(_ piece: String) async throws {
        guard !piece.isEmpty else { return }
        try await sink.write(Substring(piece))
        written += piece.utf8.count
    }

    /// Writes whatever of the final output has not been written yet.
    func finish(_ output: String) async throws {
        let utf8 = output.utf8
        guard written <= utf8.count else { throw LiquidError.invalidValue("Output sink received more bytes than the render produced") }
        guard written < utf8.count else { return }
        let start = utf8.index(utf8.startIndex, offsetBy: written)
        try await sink.write(output[start...])
        written = utf8.count
    }
}
