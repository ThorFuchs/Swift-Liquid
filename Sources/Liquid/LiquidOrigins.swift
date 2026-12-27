// SPDX-License-Identifier: Apache-2.0

/// Requests output-origin recording for one report render.
///
/// Recording is opt-in. Without it the engine renders exactly as before; with
/// it the report carries a ``LiquidOriginMap`` that names, for every byte range
/// of the output, the template bytes and input values it came from.
public struct LiquidOriginRecording: Sendable {
    /// Segments recorded precisely before the rest of the output is reported
    /// as ``LiquidSegmentInputs/unrecorded``.
    public let maxSegments: Int
    /// Input paths kept per segment; longer lists are cut and marked incomplete.
    public let maxInputsPerSegment: Int

    /// Creates a recording request.
    /// - Parameters:
    ///   - maxSegments: Precisely recorded segments, at least 1.
    ///   - maxInputsPerSegment: Input paths kept per segment, at least 1.
    public init(maxSegments: Int = 100_000, maxInputsPerSegment: Int = 32) {
        self.maxSegments = max(1, maxSegments)
        self.maxInputsPerSegment = max(1, maxInputsPerSegment)
    }
}

/// Where the bytes of one output range came from.
@nonexhaustive public enum LiquidSegmentInputs: Sendable, Hashable {
    /// Template text or engine values (counters, loop positions): no input.
    case none
    /// The unchanged value at one input path.
    case value(LiquidFieldPath)
    /// Computed from these inputs (a changing filter, a joined array). Paths
    /// are in first-use order. `complete` is false when an input of the
    /// computation is unknown or the list was cut.
    case derived([LiquidFieldPath], complete: Bool)
    /// Not established, for example a custom filter that declares no origin.
    /// `known` lists inputs that were seen on the way, in first-use order.
    case unknown(known: [LiquidFieldPath])
    /// Not recorded because the segment limit was reached.
    case unrecorded
}

/// One gapless range of rendered output and its origin.
public struct LiquidOutputSegment: Sendable {
    /// UTF-8 byte range in the report's output.
    public let output: Range<Int>
    /// The template bytes that produced this range, when established.
    /// Text trimmed by `{%-`/`-%}` reports the bytes that remain.
    public let source: LiquidSourceRange?
    /// Partial call sites from the root template inward; empty in the root.
    public let includeStack: [LiquidSourceRange]
    /// The input values the bytes came from.
    public let inputs: LiquidSegmentInputs

    /// Creates a segment.
    /// - Parameters:
    ///   - output: UTF-8 byte range in the rendered output.
    ///   - source: Where the bytes come from in a template; nil when unknown.
    ///   - includeStack: Partial call sites from the root template inward.
    ///   - inputs: The input values the bytes came from.
    public init(output: Range<Int>, source: LiquidSourceRange?, includeStack: [LiquidSourceRange] = [],
                inputs: LiquidSegmentInputs) {
        self.output = output
        self.source = source
        self.includeStack = includeStack
        self.inputs = inputs
    }
}

/// Origins of a whole rendered output, in output order and without gaps.
public struct LiquidOriginMap: Sendable {
    /// Segments sorted by output offset; together they cover the output exactly.
    public let segments: [LiquidOutputSegment]
    /// True when the segment limit was reached and later output is unrecorded.
    public let isTruncated: Bool

    /// Creates a map from gapless, sorted segments.
    /// - Parameters:
    ///   - segments: Segments sorted by output offset, covering the output exactly.
    ///   - isTruncated: Whether the segment limit was reached.
    public init(segments: [LiquidOutputSegment], isTruncated: Bool) {
        self.segments = segments
        self.isTruncated = isTruncated
    }

    /// The segment containing an output byte offset.
    /// - Parameter utf8Offset: A UTF-8 byte offset into the output.
    /// - Returns: The segment, or nil past the end.
    public func segment(at utf8Offset: Int) -> LiquidOutputSegment? {
        guard let index = firstIndex(endingAfter: utf8Offset), segments[index].output.contains(utf8Offset) else { return nil }
        return segments[index]
    }

    /// Segments that share at least one byte with a range of the output.
    /// - Parameter range: A UTF-8 byte range of the output.
    /// - Returns: The overlapping segments in output order.
    public func segments(overlapping range: Range<Int>) -> ArraySlice<LiquidOutputSegment> {
        guard !range.isEmpty, let start = firstIndex(endingAfter: range.lowerBound) else { return [] }
        var end = start
        while end < segments.count, segments[end].output.lowerBound < range.upperBound { end += 1 }
        return segments[start..<end]
    }

    private func firstIndex(endingAfter offset: Int) -> Int? {
        var low = 0, high = segments.count
        while low < high {
            let middle = (low + high) / 2
            if segments[middle].output.upperBound <= offset { low = middle + 1 } else { high = middle }
        }
        return low < segments.count ? low : nil
    }
}

/// The origin a resolving filter declares for its result.
@nonexhaustive public indirect enum LiquidValueOrigin: Sendable, Hashable {
    /// No input: a constant or a computed engine value.
    case none
    /// The unchanged value at an input path, such as a looked-up entry.
    case path(LiquidFieldPath)
    /// Computed from these inputs.
    case derived([LiquidFieldPath])
    /// An array whose elements have these origins, in element order.
    case elements([LiquidValueOrigin])
    /// Not established.
    case unknown
}

/// How a custom filter's result relates to its input and arguments.
@nonexhaustive public enum LiquidFilterOriginBehavior: Sendable, Hashable {
    /// The result's origin is not established.
    case unknown
    /// The result is computed from the input and every argument.
    case derivedFromArguments
    /// The result is the input value unchanged (or a part the engine cannot see).
    case passthrough
}

/// A resolving filter's value and the origin it declares.
public struct LiquidFilterResult: Sendable {
    /// The filter result.
    public var value: LiquidValue
    /// Where the result came from, for origin recording.
    public var origin: LiquidValueOrigin

    /// Creates a result.
    /// - Parameters:
    ///   - value: The filter result.
    ///   - origin: Its origin; `.unknown` when not established.
    public init(_ value: LiquidValue, origin: LiquidValueOrigin = .unknown) {
        self.value = value
        self.origin = origin
    }
}

// MARK: - Read sets

/// Requests a read set for one report render: what the render looked at, for
/// incremental builds that re-render only pages whose inputs changed.
public struct LiquidReadRecording: Sendable {
    /// Paths kept across all sets; past it the read set is marked truncated.
    public let maxPaths: Int

    /// Creates a read-set request.
    /// - Parameter maxPaths: Paths kept across all sets, at least 1.
    public init(maxPaths: Int = 100_000) {
        self.maxPaths = max(1, maxPaths)
    }
}

/// An input the engine could not see into.
@nonexhaustive public enum LiquidOpaqueRead: Sendable, Hashable {
    /// A custom filter that declared no origin; its own reads are unknown.
    case filter(String)
    /// A host object, read at or below this root.
    case hostValue(LiquidFieldPath)
}

/// What a render read. Paths are resolved like output origins: `post.title`
/// inside a loop is `collections.posts[1].title`.
///
/// A host re-renders when a value at or under a path in ``values`` changes,
/// when the members or order of a collection in ``enumerations`` change, when a
/// path in ``missing`` appears, when a listed partial or layout changes, when
/// the reference time matters, or when ``opaque`` is nonempty or the set is
/// truncated. Filters that look at every element (`sort`, `where`, `map`)
/// record the whole collection as a value.
public struct LiquidReadSet: Sendable, Equatable {
    /// Paths whose whole value was used: output, conditions, filter inputs.
    public let values: Set<LiquidFieldPath>
    /// Collections whose length, order or keys were used (`for`, `tablerow`, `size`).
    public let enumerations: Set<LiquidFieldPath>
    /// Paths that were looked up and did not exist.
    public let missing: Set<LiquidFieldPath>
    /// Stored names of the partials the render loaded.
    public let partials: Set<String>
    /// Layouts the render used; filled by profiles with layouts, empty otherwise.
    public let layouts: Set<String>
    /// Whether the render read the reference time (`"now"` or `"today"` with `date`).
    public let readsReferenceTime: Bool
    /// Inputs the engine could not see into.
    public let opaque: Set<LiquidOpaqueRead>
    /// True when ``LiquidReadRecording/maxPaths`` was reached.
    public let isTruncated: Bool

    /// Creates a read set.
    /// - Parameters:
    ///   - values: Paths whose whole value was used.
    ///   - enumerations: Collections whose length, order or keys were used.
    ///   - missing: Paths looked up that did not exist.
    ///   - partials: Stored names of loaded partials.
    ///   - layouts: Layouts used.
    ///   - readsReferenceTime: Whether the reference time was read.
    ///   - opaque: Inputs the engine could not see into.
    ///   - isTruncated: Whether the path limit was reached.
    public init(values: Set<LiquidFieldPath> = [], enumerations: Set<LiquidFieldPath> = [],
                missing: Set<LiquidFieldPath> = [], partials: Set<String> = [], layouts: Set<String> = [],
                readsReferenceTime: Bool = false, opaque: Set<LiquidOpaqueRead> = [], isTruncated: Bool = false) {
        self.values = values; self.enumerations = enumerations; self.missing = missing
        self.partials = partials; self.layouts = layouts; self.readsReferenceTime = readsReferenceTime
        self.opaque = opaque; self.isTruncated = isTruncated
    }
}
