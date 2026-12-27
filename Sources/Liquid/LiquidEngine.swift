// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Renders standard Shopify Liquid using state owned by each invocation.
public struct LiquidEngine: Sendable {
    /// Finite operation capacities used by this engine.
    public let limits: LiquidLimits
    /// Whether unknown filters throw rather than leave the input unchanged.
    public let strictFilters: Bool
    /// Optional base clock for `now`, `today`, and dates with missing components.
    /// A nil value captures the current time at the start of each invocation.
    public let referenceTime: Date?
    private let filters: [ScalarKey: LiquidFilter]
    private let replacedFilters: Set<ScalarKey>
    /// Creates an immutable engine with the standard filters.
    /// - Parameters:
    ///   - limits: Finite capacities charged independently by each invocation.
    ///   - strictFilters: Whether unknown filters fail instead of leaving their input unchanged.
    ///   - referenceTime: Base time for partial dates, `now` and `today`; nil captures the invocation clock.
    public init(limits: LiquidLimits = .default, strictFilters: Bool = false, referenceTime: Date? = nil) {
        self.limits = limits; self.strictFilters = strictFilters; self.referenceTime = referenceTime
        self.filters = [:]
        self.replacedFilters = []
    }

    /// Creates an engine with immutable, explicitly scoped application filters.
    /// - Parameters:
    ///   - filters: Filters available to this engine and all its supplied partials.
    ///   - limits: Capacities shared by each invocation's evaluation and filter boundaries.
    ///   - strictFilters: Whether unregistered filters fail during rendering.
    ///   - referenceTime: An optional deterministic base clock.
    /// - Throws: `LiquidError.invalidValue` for invalid, duplicate, or protected names.
    public init(filters: [LiquidFilter], limits: LiquidLimits = .default,
                strictFilters: Bool = false, referenceTime: Date? = nil) throws {
        self.limits = limits; self.strictFilters = strictFilters; self.referenceTime = referenceTime
        self.filters = try LiquidFilter.validated(filters)
        self.replacedFilters = []
    }

    /// Creates an engine whose application filters replace standard filters by name.
    ///
    /// Each name in `replacingStandardFilters` must be a standard filter name supplied in
    /// `filters`. Only that spelling is replaced; its aliases stay standard. A standard
    /// name in `filters` that is not listed is still rejected (ADR 0004).
    /// - Parameters:
    ///   - filters: Filters available to this engine and all its supplied partials.
    ///   - replacingStandardFilters: Standard filter names that `filters` replace.
    ///   - limits: Capacities shared by each invocation's evaluation and filter boundaries.
    ///   - strictFilters: Whether unregistered filters fail during rendering.
    ///   - referenceTime: An optional deterministic base clock.
    /// - Throws: `LiquidError.invalidValue` for invalid, duplicate or unlisted standard
    ///   names, or a listed name without a filter.
    public init(filters: [LiquidFilter], replacingStandardFilters: Set<String>, limits: LiquidLimits = .default,
                strictFilters: Bool = false, referenceTime: Date? = nil) throws {
        self.limits = limits; self.strictFilters = strictFilters; self.referenceTime = referenceTime
        self.filters = try LiquidFilter.validated(filters, replacingStandardFilters: replacingStandardFilters)
        self.replacedFilters = Set(replacingStandardFilters.map(ScalarKey.init))
    }

    /// Standard filter names this engine's filters replace, in ascending UTF-8 order.
    public var replacedStandardFilters: [String] {
        replacedFilters.map(\.string).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    // Engine filters plus the template profile's filters. The same name on both is
    // an error, so neither side overrides the other silently (ADR 0004).
    private func renderFilters(for profile: LiquidExtensionProfile) throws
        -> (filters: [ScalarKey: LiquidFilter], replaced: Set<ScalarKey>) {
        guard profile.hasFilters else { return (filters, replacedFilters) }
        var merged = filters
        for (key, filter) in profile.filters {
            guard merged.updateValue(filter, forKey: key) == nil else {
                throw LiquidError.invalidValue(
                    "Filter '\(key.string)' is defined by both the engine and extension profile '\(profile.name)'")
            }
        }
        return (merged, replacedFilters.union(profile.replacedFilterKeys))
    }

    // Parsed partials must share the root's profile when either carries filters, because
    // one render resolves filters once for the root and every partial.
    private func checkPartialProfiles(_ root: LiquidExtensionProfile, _ partials: some Sequence<LiquidExtensionProfile>) throws {
        for profile in partials where profile != root && (profile.hasFilters || root.hasFilters) {
            throw LiquidError.invalidValue(
                "Partial extension profile '\(profile.name)' differs from the root profile '\(root.name)'")
        }
    }

    /// Parses and inspects one source without evaluating expressions or loading partials.
    /// - Parameters:
    ///   - template: Standard Liquid source.
    ///   - syntaxMode: The same parser mode used for rendering.
    /// - Returns: Unique syntactic references, ordered by their exact UTF-8 spelling.
    /// - Throws: Syntax, source/nesting capacity, invalid-limit, or cancellation errors.
    public func inspect(template: String, syntaxMode: LiquidSyntaxMode = .lax) throws -> LiquidTemplateInspection {
        try inspect(LiquidTemplate(template, syntaxMode: syntaxMode, limits: limits, compilationSourceID: .root))
    }

    /// Inspects a reusable template under this engine's source and syntax-depth limits.
    /// Variable roots include local reads and unreachable branches, not just required inputs.
    /// Filters are reported regardless of registration; callbacks are never invoked.
    /// - Parameter template: A reusable template whose original parser mode is retained.
    /// - Returns: Unique syntactic references in exact UTF-8 order.
    /// - Throws: Invalid-limit, source/depth capacity or cancellation errors.
    public func inspect(_ template: LiquidTemplate) throws -> LiquidTemplateInspection {
        try Task.checkCancellation()
        try checkSources(template.source, partials: EmptyCollection<String>())
        return try inspectTemplate(template.ast, limits: limits)
    }

    /// Parses and renders a template with explicit variables and partial sources.
    /// - Parameters:
    ///   - template: Standard Liquid source.
    ///   - context: Values available to the template.
    ///   - templates: Partial sources addressed by `include` and `render`.
    ///   - syntaxMode: Shopify parsing mode applied to the root and all partials.
    /// - Returns: The complete rendered output.
    /// - Throws: Syntax, runtime, or cancellation errors.
    @concurrent public func render(template: String, context: LiquidObject = [:], templates: [String: String] = [:], syntaxMode: LiquidSyntaxMode = .lax) async throws -> String {
        let sourceBytes = try checkSources(template, partials: templates.values)
        let root = try LiquidTemplate(template, syntaxMode: syntaxMode, limits: limits, compilationSourceID: .root)
        return try await perform(root.ast, context: context, syntaxMode: syntaxMode,
            loader: .sources(.init(sources: templates, syntaxMode: syntaxMode, extensionProfile: .standard, limits: limits)),
            sourceBytes: sourceBytes, recovering: false, measurement: nil).result.output
    }

    /// Renders source with explicitly registered root host objects.
    /// - Parameters:
    ///   - template: Standard Liquid source.
    ///   - context: Ordinary typed values available to the template.
    ///   - hostObjects: Root bindings exposing explicitly registered properties.
    ///   - templates: Explicit partial sources.
    ///   - syntaxMode: Parser mode applied to the root and its partials.
    /// - Returns: The complete rendered output.
    /// - Throws: Invalid bindings, callback, syntax, runtime, quota or cancellation errors.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(parsedPartials), hostObjects: hostObjects). Removed in 5.0.")
    @concurrent public func render(template: String, context: LiquidObject = [:], hostObjects: [LiquidHostObject],
                       templates: [String: String] = [:], syntaxMode: LiquidSyntaxMode = .lax) async throws -> String {
        let sourceBytes = try checkSources(template, partials: templates.values)
        let root = try LiquidTemplate(template, syntaxMode: syntaxMode, limits: limits, compilationSourceID: .root)
        return try await perform(root.ast, context: context, syntaxMode: syntaxMode,
            loader: .sources(.init(sources: templates, syntaxMode: syntaxMode, extensionProfile: .standard, limits: limits)),
            sourceBytes: sourceBytes, recovering: false, measurement: nil, hostObjects: hostObjects).result.output
    }

    /// Renders a reusable parsed template with explicit root host objects.
    /// - Parameters:
    ///   - template: An immutable parsed template.
    ///   - context: Ordinary typed values available to the template.
    ///   - hostObjects: Root bindings exposing explicitly registered properties.
    ///   - templates: Explicit parsed partials.
    /// - Returns: The complete rendered output.
    /// - Throws: Invalid bindings, callback, runtime, quota or cancellation errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(templates), hostObjects: hostObjects). Removed in 5.0.")
    @concurrent public func render(_ template: LiquidTemplate, context: LiquidObject = [:], hostObjects: [LiquidHostObject],
                       templates: [String: LiquidTemplate] = [:]) async throws -> String {
        try Task.checkCancellation()
        try limits.validate()
        let sourceBytes = try checkSources(template.source, partials: templates.values.lazy.map(\.source))
        try checkPartialProfiles(template.extensionProfile, templates.values.lazy.map(\.extensionProfile))
        return try await perform(template.ast, context: context, syntaxMode: template.syntaxMode,
            loader: TemplateLoader(templates: templates), sourceBytes: sourceBytes,
            recovering: false, measurement: nil, hostObjects: hostObjects,
            profile: template.extensionProfile).result.output
    }

    /// Renders a parsed template without repeating its parsing work.
    /// - Parameters:
    ///   - template: An immutable parsed template.
    ///   - context: Values available to this invocation.
    ///   - templates: Parsed partials addressed by `include` and `render`.
    /// - Returns: The complete rendered output.
    /// - Throws: Runtime or cancellation errors.
    @concurrent public func render(_ template: LiquidTemplate, context: LiquidObject = [:], templates: [String: LiquidTemplate] = [:]) async throws -> String {
        try await perform(template, context: context, templates: templates, recovering: false).result.output
    }

    /// Renders a parsed root with source partials parsed on first use.
    /// - Parameters:
    ///   - template: An immutable parsed root.
    ///   - context: Values available to this invocation.
    ///   - partialSources: Named sources admitted together and parsed when selected.
    ///   - resolver: Optional host policy mapping requested names to supplied sources.
    /// - Returns: The complete rendered output.
    /// - Throws: Syntax, runtime, admission, limit, host or cancellation errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .lazySources(partialSources, resolver: resolver)). Removed in 5.0.")
    @concurrent public func render(_ template: LiquidTemplate, context: LiquidObject = [:],
                       partialSources: [String: String], resolver: LiquidTemplateNameResolver? = nil) async throws -> String {
        try await performSources(template, context: context, sources: partialSources, resolver: resolver, recovering: false, locateFailures: false).result.output
    }

    /// Renders a parsed template, throwing `LiquidRenderFailure` for the first
    /// recoverable Liquid runtime error, with its source location when available.
    /// Cancellation, capacity, security and unexpected host errors still throw.
    /// - Parameters:
    ///   - template: An immutable parsed root template.
    ///   - context: Values admitted for this invocation.
    ///   - templates: Parsed partial templates addressed by name.
    /// - Returns: The complete output when rendering succeeds.
    /// - Throws: A located Liquid failure, or an unchanged terminal error.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(templates)); a failure then throws LiquidOperationFailure with its source location. Removed in 5.0.")
    @concurrent public func renderLocatingFailures(_ template: LiquidTemplate, context: LiquidObject = [:],
                                       templates: [String: LiquidTemplate] = [:]) async throws -> String {
        try await perform(template, context: context, templates: templates, recovering: false, locateFailures: true).result.output
    }

    /// Renders a parsed root with source partials parsed on first use.
    /// - Parameters:
    ///   - template: An immutable parsed root.
    ///   - context: Values available to this invocation.
    ///   - partialSources: Named sources admitted together and parsed when selected.
    ///   - resolver: Optional host policy mapping requested names to supplied sources.
    /// - Returns: Complete output.
    /// - Throws: A located Liquid failure or a terminal syntax, limit, host or cancellation error.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .lazySources(partialSources, resolver: resolver)); a failure then throws LiquidOperationFailure with its source location. Removed in 5.0.")
    @concurrent public func renderLocatingFailures(_ template: LiquidTemplate, context: LiquidObject = [:],
                                       partialSources: [String: String], resolver: LiquidTemplateNameResolver? = nil) async throws -> String {
        try await performSources(template, context: context, sources: partialSources, resolver: resolver, recovering: false, locateFailures: true).result.output
    }

    /// Renders source while retaining recovered Liquid runtime diagnostics.
    /// Syntax errors, cancellation, unsupported values and quota failures still throw.
    /// - Parameters:
    ///   - template: Liquid source parsed for this invocation.
    ///   - context: Typed values admitted under the invocation's cumulative quotas.
    ///   - templates: Explicit partial sources, including unused sources in admission.
    ///   - syntaxMode: Parser mode applied to the root and every supplied partial.
    /// - Returns: Complete output, recovered diagnostics.
    /// - Throws: Syntax, runtime, invalid-value, quota or cancellation errors.
    ///   Only explicitly recoverable Liquid failures become diagnostics; other host errors propagate.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(parsedPartials), policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(template: String, context: LiquidObject = [:], templates: [String: String] = [:], syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidRenderResult {
        let sourceBytes = try checkSources(template, partials: templates.values)
        let root = try LiquidTemplate(template, syntaxMode: syntaxMode, limits: limits, compilationSourceID: .root)
        return try await perform(root.ast, context: context, syntaxMode: syntaxMode,
            loader: .sources(.init(sources: templates, syntaxMode: syntaxMode, extensionProfile: .standard, limits: limits)),
            sourceBytes: sourceBytes, recovering: true, measurement: nil).result
    }

    /// Renders source with explicit host objects and recovered Liquid diagnostics.
    /// - Parameters:
    ///   - template: Liquid source parsed for this invocation.
    ///   - context: Ordinary typed values available to the template.
    ///   - hostObjects: Explicit root host objects.
    ///   - templates: Explicit partial sources.
    ///   - syntaxMode: Parser mode applied to the root and its partials.
    /// - Returns: Complete output and recovered diagnostics.
    /// - Throws: Syntax, unexpected host, invalid-value, quota or cancellation errors.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(parsedPartials), hostObjects: hostObjects, policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(template: String, context: LiquidObject = [:], hostObjects: [LiquidHostObject],
                                      templates: [String: String] = [:], syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidRenderResult {
        let sourceBytes = try checkSources(template, partials: templates.values)
        let root = try LiquidTemplate(template, syntaxMode: syntaxMode, limits: limits, compilationSourceID: .root)
        return try await perform(root.ast, context: context, syntaxMode: syntaxMode,
            loader: .sources(.init(sources: templates, syntaxMode: syntaxMode, extensionProfile: .standard, limits: limits)),
            sourceBytes: sourceBytes, recovering: true, measurement: nil, hostObjects: hostObjects).result
    }

    /// Renders a parsed template with explicit host objects and recovered diagnostics.
    /// - Parameters:
    ///   - template: An immutable parsed root.
    ///   - context: Ordinary typed values available to the template.
    ///   - hostObjects: Explicit root host objects.
    ///   - templates: Explicit parsed partials.
    /// - Returns: Complete output and recovered diagnostics.
    /// - Throws: Unexpected host, invalid-value, quota or cancellation errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(templates), hostObjects: hostObjects, policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(_ template: LiquidTemplate, context: LiquidObject = [:], hostObjects: [LiquidHostObject],
                                      templates: [String: LiquidTemplate] = [:]) async throws -> LiquidRenderResult {
        try Task.checkCancellation()
        try limits.validate()
        let sourceBytes = try checkSources(template.source, partials: templates.values.lazy.map(\.source))
        try checkPartialProfiles(template.extensionProfile, templates.values.lazy.map(\.extensionProfile))
        return try await perform(template.ast, context: context, syntaxMode: template.syntaxMode,
            loader: TemplateLoader(templates: templates), sourceBytes: sourceBytes,
            recovering: true, measurement: nil, hostObjects: hostObjects, profile: template.extensionProfile).result
    }

    /// Renders a reusable template and returns output together with recovered errors.
    /// - Parameters:
    ///   - template: An immutable parsed template, reused without parsing.
    ///   - context: Typed values admitted under the invocation's cumulative quotas.
    ///   - templates: Explicit parsed partials; each retains its original parser mode.
    /// - Returns: Complete output, recovered diagnostics.
    /// - Throws: runtime, invalid-value, quota or cancellation errors.
    ///   Only explicitly recoverable Liquid failures become diagnostics; other host errors propagate.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(templates), policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(_ template: LiquidTemplate, context: LiquidObject = [:], templates: [String: LiquidTemplate] = [:]) async throws -> LiquidRenderResult {
        try await perform(template, context: context, templates: templates, recovering: true).result
    }

    /// Renders a parsed root with source partials parsed on first use and explicit recovery.
    /// - Parameters:
    ///   - template: An immutable parsed root.
    ///   - context: Values available to this invocation.
    ///   - partialSources: Named sources admitted together and parsed when selected.
    ///   - resolver: Optional host policy mapping requested names to supplied sources.
    /// - Returns: Complete output and recovered diagnostics.
    /// - Throws: Syntax, admission, limit, host or cancellation errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .lazySources(partialSources, resolver: resolver), policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(_ template: LiquidTemplate, context: LiquidObject = [:],
                                      partialSources: [String: String], resolver: LiquidTemplateNameResolver? = nil) async throws -> LiquidRenderResult {
        try await performSources(template, context: context, sources: partialSources, resolver: resolver, recovering: true).result
    }

    /// Renders a parsed root with explicit host objects, source partials and diagnostics.
    /// - Parameters:
    ///   - template: An immutable parsed root.
    ///   - context: Ordinary typed values available to the template.
    ///   - hostObjects: Explicit root host objects.
    ///   - partialSources: Named sources parsed on first selection.
    ///   - resolver: Optional policy for resolving supplied partial names.
    /// - Returns: Complete output and recovered diagnostics.
    /// - Throws: Syntax, admission, limit, unexpected host or cancellation errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .lazySources(partialSources, resolver: resolver), hostObjects: hostObjects, policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(_ template: LiquidTemplate, context: LiquidObject = [:], hostObjects: [LiquidHostObject],
                                      partialSources: [String: String], resolver: LiquidTemplateNameResolver? = nil) async throws -> LiquidRenderResult {
        try await performSources(template, context: context, sources: partialSources, resolver: resolver,
                                 recovering: true, hostObjects: hostObjects).result
    }

    /// Parses and renders source with opt-in timing and cumulative budget observations.
    /// Uses the same throwing behavior as `render`; failures return no metrics.
    /// - Parameters:
    ///   - template: Liquid source parsed for this invocation.
    ///   - context: Typed values admitted under the invocation's cumulative quotas.
    ///   - templates: Explicit partial sources, including unused sources in admission.
    ///   - syntaxMode: Parser mode applied to the root and every supplied partial.
    /// - Returns: Complete output and timing/budget observations.
    /// - Throws: Syntax, runtime, invalid-value, quota or cancellation errors.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(parsedPartials), collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithMetrics(template: String, context: LiquidObject = [:], templates: [String: String] = [:], syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidMeasuredRenderResult {
        try await measureSource(template, context: context, templates: templates, syntaxMode: syntaxMode, recovering: false)
    }

    /// Measures a reusable template without parsing; `parseDuration` is nil.
    /// - Parameters:
    ///   - template: An immutable parsed template, reused without parsing.
    ///   - context: Typed values admitted under the invocation's cumulative quotas.
    ///   - templates: Explicit parsed partials; each retains its original parser mode.
    /// - Returns: Complete output and timing/budget observations.
    /// - Throws: runtime, invalid-value, quota or cancellation errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(templates), collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithMetrics(_ template: LiquidTemplate, context: LiquidObject = [:], templates: [String: LiquidTemplate] = [:]) async throws -> LiquidMeasuredRenderResult {
        try await measure(template, context: context, templates: templates, recovering: false,
                          measurement: .init(start: ContinuousClock().now, parseDuration: nil))
    }

    /// Parses and measures source with the explicit recovery behavior of `renderWithDiagnostics`.
    /// Recovered output retains diagnostics; operational and unexpected host failures still throw.
    /// - Parameters:
    ///   - template: Liquid source parsed for this invocation.
    ///   - context: Typed values admitted under the invocation's cumulative quotas.
    ///   - templates: Explicit partial sources, including unused sources in admission.
    ///   - syntaxMode: Parser mode applied to the root and every supplied partial.
    /// - Returns: Complete output, recovered diagnostics and timing/budget observations.
    /// - Throws: Syntax, runtime, invalid-value, quota or cancellation errors.
    ///   Only explicitly recoverable Liquid failures become diagnostics; other host errors propagate.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(parsedPartials), policy: .recover, collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithDiagnosticsAndMetrics(template: String, context: LiquidObject = [:], templates: [String: String] = [:], syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidMeasuredRenderResult {
        try await measureSource(template, context: context, templates: templates, syntaxMode: syntaxMode, recovering: true)
    }

    /// Measures a reusable template while retaining explicitly recovered diagnostics.
    /// - Parameters:
    ///   - template: An immutable parsed template, reused without parsing.
    ///   - context: Typed values admitted under the invocation's cumulative quotas.
    ///   - templates: Explicit parsed partials; each retains its original parser mode.
    /// - Returns: Complete output, recovered diagnostics and timing/budget observations.
    /// - Throws: runtime, invalid-value, quota or cancellation errors.
    ///   Only explicitly recoverable Liquid failures become diagnostics; other host errors propagate.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .parsed(templates), policy: .recover, collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithDiagnosticsAndMetrics(_ template: LiquidTemplate, context: LiquidObject = [:], templates: [String: LiquidTemplate] = [:]) async throws -> LiquidMeasuredRenderResult {
        try await measure(template, context: context, templates: templates, recovering: true,
                          measurement: .init(start: ContinuousClock().now, parseDuration: nil))
    }

    /// Renders an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Failures throw without partial output.
    /// Parsed content retains its original parser mode and is depth-validated.
    /// - Parameters:
    ///   - template: Root source parsed under syntaxMode.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .exactRegistry(registry, syntaxMode: syntaxMode)). Removed in 5.0.")
    @concurrent public func render(template: String, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> String {
        let execution = try await performExact(.raw(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: false, measuring: false)
        return execution.result.output
    }

    /// Renders an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Failures throw without partial output.
    /// Parsed content retains its original parser mode and is depth-validated.
    /// - Parameters:
    ///   - template: An immutable parsed root, retained without reparsing.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @concurrent public func render(_ template: LiquidTemplate, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> String {
        let execution = try await performExact(.parsed(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: false, measuring: false)
        return execution.result.output
    }

    /// Renders an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Explicitly recoverable runtime failures become diagnostics.
    /// Parsed content retains its original parser mode and is depth-validated.
    /// - Parameters:
    ///   - template: Root source parsed under syntaxMode.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output and recovered diagnostics.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .exactRegistry(registry, syntaxMode: syntaxMode), policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(template: String, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidRenderResult {
        let execution = try await performExact(.raw(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: true, measuring: false)
        return execution.result
    }

    /// Renders an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Explicitly recoverable runtime failures become diagnostics.
    /// Parsed content retains its original parser mode and is depth-validated.
    /// - Parameters:
    ///   - template: An immutable parsed root, retained without reparsing.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output and recovered diagnostics.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .exactRegistry(registry, syntaxMode: syntaxMode), policy: .recover). Removed in 5.0.")
    @concurrent public func renderWithDiagnostics(_ template: LiquidTemplate, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidRenderResult {
        let execution = try await performExact(.parsed(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: true, measuring: false)
        return execution.result
    }

    /// Measures an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Failures throw without partial output.
    /// Parse duration sums actual raw root/entry construction; nil if all are parsed.
    /// - Parameters:
    ///   - template: Root source parsed under syntaxMode.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output and successful metrics.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .exactRegistry(registry, syntaxMode: syntaxMode), collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithMetrics(template: String, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidMeasuredRenderResult {
        let execution = try await performExact(.raw(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: false, measuring: true)
        return LiquidMeasuredRenderResult(result: execution.result, metrics: execution.metrics!)
    }

    /// Measures an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Failures throw without partial output.
    /// Parse duration sums actual raw root/entry construction; nil if all are parsed.
    /// - Parameters:
    ///   - template: An immutable parsed root, retained without reparsing.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output and successful metrics.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .exactRegistry(registry, syntaxMode: syntaxMode), collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithMetrics(_ template: LiquidTemplate, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidMeasuredRenderResult {
        let execution = try await performExact(.parsed(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: false, measuring: true)
        return LiquidMeasuredRenderResult(result: execution.result, metrics: execution.metrics!)
    }

    /// Measures an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Explicitly recoverable runtime failures become diagnostics.
    /// Parse duration sums actual raw root/entry construction; nil if all are parsed.
    /// - Parameters:
    ///   - template: Root source parsed under syntaxMode.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output, diagnostics and successful metrics.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @available(*, deprecated, message: "Parse the root and partials with LiquidTemplate(_:syntaxMode:), then use renderReport(_:context:options:) with LiquidReportOptions(composition: .exactRegistry(registry, syntaxMode: syntaxMode), policy: .recover, collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithDiagnosticsAndMetrics(template: String, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidMeasuredRenderResult {
        let execution = try await performExact(.raw(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: true, measuring: true)
        return LiquidMeasuredRenderResult(result: execution.result, metrics: execution.metrics!)
    }

    /// Measures an exact-name registry using the existing invocation-owned evaluator.
    /// All root/entry sources are admitted and prepared before callbacks. Explicitly recoverable runtime failures become diagnostics.
    /// Parse duration sums actual raw root/entry construction; nil if all are parsed.
    /// - Parameters:
    ///   - template: An immutable parsed root, retained without reparsing.
    ///   - context: Typed values admitted under the single invocation budget.
    ///   - registry: Ordered exact UTF-8 partial names and raw or parsed content.
    ///   - syntaxMode: Parser mode for raw content only, including raw registry entries.
    /// - Returns: Complete output, diagnostics and successful metrics.
    /// - Throws: Syntax, admission, runtime, quota, cancellation or original host errors.
    @available(*, deprecated, message: "Use renderReport(_:context:options:) with LiquidReportOptions(composition: .exactRegistry(registry, syntaxMode: syntaxMode), policy: .recover, collectMetrics: true). Removed in 5.0.")
    @concurrent public func renderWithDiagnosticsAndMetrics(_ template: LiquidTemplate, context: LiquidObject = [:],
                       registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode = .lax) async throws -> LiquidMeasuredRenderResult {
        let execution = try await performExact(.parsed(template), context: context, registry: registry,
            syntaxMode: syntaxMode, recovering: true, measuring: true)
        return LiquidMeasuredRenderResult(result: execution.result, metrics: execution.metrics!)
    }

    private struct Measurement {
        let start: ContinuousClock.Instant
        let parseDuration: Duration?
    }

    private func measureSource(_ source: String, context: LiquidObject, templates: [String: String],
                               syntaxMode: LiquidSyntaxMode, recovering: Bool) async throws -> LiquidMeasuredRenderResult {
        let clock = ContinuousClock()
        let start = clock.now
        let sourceBytes = try checkSources(source, partials: templates.values)
        let parseStart = clock.now
        let root = try LiquidTemplate(source, syntaxMode: syntaxMode, limits: limits, compilationSourceID: .root)
        let parseDuration = parseStart.duration(to: clock.now)
        let execution = try await perform(root.ast, context: context, syntaxMode: syntaxMode,
            loader: .sources(.init(sources: templates, syntaxMode: syntaxMode, extensionProfile: .standard, limits: limits)),
            sourceBytes: sourceBytes, recovering: recovering, measurement: .init(start: start, parseDuration: parseDuration))
        return LiquidMeasuredRenderResult(result: execution.result, metrics: execution.metrics!)
    }

    private func measure(_ template: LiquidTemplate, context: LiquidObject, templates: [String: LiquidTemplate],
                         recovering: Bool, measurement: Measurement) async throws -> LiquidMeasuredRenderResult {
        let execution = try await perform(template, context: context, templates: templates,
                                          recovering: recovering, measurement: measurement)
        // A supplied measurement always snapshots metrics after successful output admission.
        return LiquidMeasuredRenderResult(result: execution.result, metrics: execution.metrics!)
    }

    private func perform(_ template: LiquidTemplate, context: LiquidObject, templates: [String: LiquidTemplate],
                         recovering: Bool, measurement: Measurement? = nil, locateFailures: Bool = false,
                         hostObjects: [LiquidHostObject] = [], reportMode: Bool = false,
                         observers: RenderObservers? = nil) async throws -> (result: LiquidRenderResult, metrics: LiquidRenderMetrics?) {
        try Task.checkCancellation()
        try limits.validate()
        let sourceBytes = try checkSources(template.source, partials: templates.values.lazy.map(\.source))
        if reportMode {
            try validateTemplate(template.ast, limits: limits)
            for partial in templates.values {
                try Task.checkCancellation()
                try validateTemplate(partial.ast, limits: limits)
            }
        }
        try checkPartialProfiles(template.extensionProfile, templates.values.lazy.map(\.extensionProfile))
        let active = try renderFilters(for: template.extensionProfile).filters
        return try await perform(template.ast, context: context, syntaxMode: template.syntaxMode,
            loader: TemplateLoader(templates: templates), sourceBytes: sourceBytes,
            recovering: recovering, measurement: measurement, locateFailures: locateFailures,
            hostObjects: hostObjects, reportMode: reportMode, profile: template.extensionProfile, observers: observers,
            mayCallFilter: !active.isEmpty && hostObjects.isEmpty
                && (template.callsAny(of: active) || templates.values.contains { $0.callsAny(of: active) }))
    }

    private func performSources(_ template: LiquidTemplate, context: LiquidObject, sources: [String: String], resolver: LiquidTemplateNameResolver?,
                                recovering: Bool, locateFailures: Bool = false, hostObjects: [LiquidHostObject] = [],
                                measurement: Measurement? = nil, reportMode: Bool = false,
                                observers: RenderObservers? = nil) async throws -> (result: LiquidRenderResult, metrics: LiquidRenderMetrics?) {
        try Task.checkCancellation()
        let sourceBytes = try checkSources(template.source, partials: sources.values)
        if reportMode { try validateTemplate(template.ast, limits: limits) }
        return try await perform(template.ast, context: context, syntaxMode: template.syntaxMode,
            loader: .sources(.init(sources: sources, syntaxMode: template.syntaxMode,
                                   extensionProfile: template.extensionProfile, limits: limits, resolver: resolver)),
            sourceBytes: sourceBytes, recovering: recovering, measurement: measurement, locateFailures: locateFailures,
            hostObjects: hostObjects, reportMode: reportMode, profile: template.extensionProfile, observers: observers)
    }

    // Both legacy and exact preparation converge here: one context, budget,
    // evaluator, recovery collection, output admission and metrics snapshot.
    private func perform(_ ast: ASTNode, context: LiquidObject, syntaxMode: LiquidSyntaxMode = .lax, loader: TemplateLoader,
                         sourceBytes: Int, recovering: Bool, measurement: Measurement?, locateFailures: Bool = false,
                         hostObjects: [LiquidHostObject] = [], reportMode: Bool = false,
                         profile: LiquidExtensionProfile = .standard, observers: RenderObservers? = nil,
                         mayCallFilter: Bool? = nil,
                         environment: LiquidSystemEnvironment? = nil) async throws -> (result: LiquidRenderResult, metrics: LiquidRenderMetrics?) {
        let (filters, replaced) = try renderFilters(for: profile)
        // Only application filters and host objects can suspend. A render that
        // reaches neither takes the generated synchronous path, which produces
        // the same output without the per-call task frames of the async renderer.
        // Called-filter sets list only nonstandard names, so an engine or profile that
        // replaces standard filters always takes the asynchronous path. Origin recording,
        // read sets and sinks run on the async path only (their hooks are not in the
        // generated synchronous copy).
        // A closed system environment keeps its own rule: any application filter
        // means the asynchronous path, as in render(_:environment:registry:).
        let synchronous = observers == nil && hostObjects.isEmpty && replaced.isEmpty && !profile.hasCallbackTags
            && !(environment != nil && !filters.isEmpty) && !(mayCallFilter ?? (!filters.isEmpty
            && (calledFilterNames(ast).contains { filters[$0] != nil } || loader.mayCallFilter(in: filters))))
        let renderer = Renderer(configuration: .init(strictMode: strictFilters), limits: limits,
            recoveryEnabled: recovering, locateFailures: locateFailures, referenceTime: referenceTime ?? Date(), filters: filters,
            replacedStandardFilters: replaced, systemContextEnabled: environment != nil,
            hostContextEnabled: !hostObjects.isEmpty, reportMode: reportMode)
        try admit(context, budget: renderer.budget)
        renderer.setTemplateLoader(loader)
        renderer.filterSyntaxMode = syntaxMode
        renderer.filterProfile = profile
        // Read sets reuse origin tracking to resolve loop variables to entries;
        // parts reuse its partial call sites for their include stacks.
        let recorder = (observers?.origins ?? (observers?.reads != nil || observers?.parts != nil ? LiquidOriginRecording() : nil))
            .map { OriginRecorder($0, reads: observers?.reads) }
        if let recorder { renderer.recordOrigins(recorder) }
        let partRecorder = observers?.parts.map(PartRecorder.init)
        renderer.partRecorder = partRecorder
        let sinkWriter = observers?.sink.map(SinkWriter.init)
        if let sinkWriter { renderer.sinkWriter = sinkWriter }
        var roots = context.entries.map { ($0.key, $0.value.runtimeValue) }
        if let environment {
            // Same admission as render(_:environment:registry:): every root is
            // one context value, and its tree is charged while it is bridged.
            guard environment.entries.count <= renderer.budget.remainingValues else {
                throw LiquidError.limitExceeded("contextValues")
            }
            roots.reserveCapacity(roots.count + environment.entries.count)
            for entry in environment.entries {
                try renderer.budget.step()
                roots.append((entry.name, try renderer.systemRuntime(entry.value)))
            }
        }
        if !hostObjects.isEmpty {
            var names = Set(context.entries.map { ScalarKey($0.key) })
            for object in hostObjects {
                try renderer.budget.filterValue(depth: 1)
                guard !object.name.isEmpty, object.name != "self", object.name.utf8.count <= limits.outputBytes,
                      names.insert(ScalarKey(object.name)).inserted else {
                    throw LiquidError.invalidValue("Invalid or duplicate host object name")
                }
                var properties = Set<ScalarKey>()
                for property in object.properties {
                    try renderer.budget.filterValue(depth: 2)
                    guard !property.name.isEmpty, property.name.utf8.count <= limits.outputBytes,
                          properties.insert(ScalarKey(property.name)).inserted else {
                        throw LiquidError.invalidValue("Invalid or duplicate host property name")
                    }
                }
                var prefixes = Set<ScalarKey>()
                for property in object.dynamicProperties {
                    try renderer.budget.filterValue(depth: 2)
                    guard !property.prefix.isEmpty, property.prefix.utf8.count <= limits.outputBytes,
                          prefixes.insert(ScalarKey(property.prefix)).inserted else {
                        throw LiquidError.invalidValue("Invalid or duplicate host dynamic property prefix")
                    }
                }
                if object.indexer != nil { try renderer.budget.filterValue(depth: 2) }
                if object.booleanValue != nil || object.numberValue != nil { try renderer.budget.filterValue(depth: 2) }
                if let string = object.stringValue {
                    renderer.boxedStringContextEnabled = true
                    try renderer.budget.filterValue(depth: 2)
                    if let value = string.value, value.utf8.count > limits.outputBytes { throw LiquidError.limitExceeded("outputBytes") }
                }
                if let displayName = object.opaqueDisplayName {
                    renderer.hostOpaqueContextEnabled = true
                    try renderer.budget.filterValue(depth: 2)
                    guard displayName.utf8.count <= limits.outputBytes else { throw LiquidError.limitExceeded("outputBytes") }
                    roots.append((object.name, .hostOpaque(RuntimeHostOpaque(displayName: displayName))))
                } else if let node = object.nodeValue {
                    renderer.hostNodeContextEnabled = true
                    roots.append((object.name, .hostNode(try renderer.admitHostNode(node, depth: 1, chargeRoot: false))))
                } else if let sequence = object.sequenceValue {
                    renderer.hostSequenceContextEnabled = true
                    guard sequence.displayName.utf8.count <= limits.outputBytes else { throw LiquidError.limitExceeded("outputBytes") }
                    guard sequence.values.count <= renderer.budget.remainingValues else { throw LiquidError.limitExceeded("contextValues") }
                    var bridge = FilterValueBridge(budget: renderer.budget)
                    var values: [RuntimeValue] = []
                    values.reserveCapacity(sequence.values.count)
                    for value in sequence.values { values.append(try bridge.write(value, depth: 2)) }
                    roots.append((object.name, .hostSequence(RuntimeHostSequence(values: values, displayName: sequence.displayName))))
                } else if let elements = object.arrayValues {
                    guard elements.count <= renderer.budget.remainingValues else { throw LiquidError.limitExceeded("contextValues") }
                    var bridge = FilterValueBridge(budget: renderer.budget)
                    var values: [RuntimeValue] = []
                    values.reserveCapacity(elements.count)
                    for element in elements {
                        switch element {
                        case .value(let value): values.append(try bridge.write(value, depth: 2))
                        case .boxedString(let value):
                            renderer.boxedStringContextEnabled = true
                            try renderer.budget.filterValue(depth: 2)
                            if let value { try bridge.key(value) }
                            values.append(.hostString(RuntimeHostString(value: value, identity: RuntimeHostStringIdentity())))
                        }
                    }
                    roots.append((object.name, .array(values)))
                } else {
                    roots.append((object.name, .hostObject(object)))
                }
            }
        }
        let values = RuntimeVariables(roots)
        do {
            // Only custom filters and host objects can suspend. Without them the
            // generated synchronous path renders the same output without the
            // per-call task frames of the async renderer.
            let output = synchronous
                ? try renderer.renderSynchronously(ast, with: values)
                : try await renderer.render(ast, with: values)
            try renderer.budget.output(output)
            try await sinkWriter?.finish(output)
            let metrics = measurement.map {
                LiquidRenderMetrics(totalDuration: $0.start.duration(to: ContinuousClock().now),
                    parseDuration: $0.parseDuration, sourceBytes: sourceBytes, outputBytes: output.utf8.count,
                    renderSteps: limits.renderSteps - renderer.budget.remainingSteps,
                    loopIterations: limits.loopIterations - renderer.budget.remainingIterations,
                    admittedValues: limits.contextValues - renderer.budget.remainingValues)
            }
            try Task.checkCancellation()
            guard let observers else {
                return (LiquidRenderResult(output: output, diagnostics: renderer.diagnostics,
                                           reportIssues: renderer.reportIssues), metrics)
            }
            let observed = ObservedRender(origins: observers.origins == nil ? nil : recorder?.finish(output: output),
                                          reads: recorder?.readSet, parts: partRecorder?.parts,
                                          outputByteCount: output.utf8.count)
            return (LiquidRenderResult(output: sinkWriter == nil ? output : "", diagnostics: renderer.diagnostics,
                                       reportIssues: renderer.reportIssues, observed: observed), metrics)
        } catch {
            if reportMode {
                let written = sinkWriter?.written ?? 0
                if error is ForeignCallbackFailure || error is CancellationError { throw error }
                if let renderError = error as? RenderError {
                    throw LiquidOperationFailure(issue: renderer.firstReportIssue ?? renderer.reportIssue(renderError, location: nil, name: nil),
                                                 bytesWritten: written)
                }
                if let issue = reportKnownIssue(error, phase: .rendering) { throw LiquidOperationFailure(issue: issue, bytesWritten: written) }
                throw error
            }
            if locateFailures, error is RenderError, let diagnostic = renderer.firstFailure {
                throw LiquidRenderFailure(diagnostic: diagnostic)
            }
            throw publicError(error)
        }
    }

    private func performExact(_ root: LiquidTemplateRegistry.Content, context: LiquidObject,
                              registry: LiquidTemplateRegistry, syntaxMode: LiquidSyntaxMode,
                              recovering: Bool, measuring: Bool, reportMode: Bool = false,
                              measurementStart: ContinuousClock.Instant? = nil,
                              observers: RenderObservers? = nil) async throws -> (result: LiquidRenderResult, metrics: LiquidRenderMetrics?) {
        let start = measuring ? (measurementStart ?? ContinuousClock().now) : nil
        let prepared = try prepareExact(root, registry: registry, syntaxMode: syntaxMode, measuring: measuring,
                                        captureReportSource: reportMode)
        let measurement = start.map { Measurement(start: $0, parseDuration: prepared.parseDuration) }
        let profile: LiquidExtensionProfile
        let preparedSyntaxMode: LiquidSyntaxMode
        if case .parsed(let template) = root {
            profile = template.extensionProfile
            preparedSyntaxMode = template.syntaxMode
        } else {
            profile = .standard
            preparedSyntaxMode = syntaxMode
        }
        try checkPartialProfiles(profile, registry.entries.lazy.compactMap { entry -> LiquidExtensionProfile? in
            if case .parsed(let template) = entry.content { return template.extensionProfile }
            return nil
        })
        return try await perform(prepared.root, context: context, syntaxMode: preparedSyntaxMode,
            loader: .exact(prepared.templates), sourceBytes: prepared.sourceBytes,
            recovering: recovering, measurement: measurement, locateFailures: reportMode && !recovering, reportMode: reportMode,
            profile: profile, observers: observers)
    }

    /// Renders a parsed extended template with an admitted resident environment.
    /// The root and parsed entries must have the same syntax and extension profiles;
    /// raw registry entries use the root profiles. The registry remains exact.
    /// Admission does not certify Content provenance or an output placement.
    /// - Parameters:
    ///   - template: Parsed root with the closed system profile.
    ///   - environment: Admitted resident values for this invocation.
    ///   - registry: Explicit exact-name partials with matching profiles.
    /// - Returns: Complete rendered output.
    /// - Throws: Profile, availability, runtime, quota or cancellation errors.
    @concurrent public func render(_ template: LiquidTemplate, environment: LiquidSystemEnvironment,
                       registry: LiquidTemplateRegistry) async throws -> String {
        try Task.checkCancellation()
        guard template.extensionProfile.isClosedSystem else { throw LiquidSystemError.incompatibleProfile }
        let prepared = try prepareExact(.parsed(template), registry: registry, syntaxMode: template.syntaxMode,
                                        measuring: false, extensionProfile: template.extensionProfile)
        let (filters, replaced) = try renderFilters(for: template.extensionProfile)
        let renderer = Renderer(configuration: .init(strictMode: strictFilters), limits: limits,
                                recoveryEnabled: false, referenceTime: referenceTime ?? Date(),
                                filters: filters, replacedStandardFilters: replaced, systemContextEnabled: true)
        renderer.filterSyntaxMode = template.syntaxMode
        renderer.filterProfile = template.extensionProfile
        guard environment.entries.count <= renderer.budget.remainingValues else {
            throw LiquidError.limitExceeded("contextValues")
        }
        var roots: [(String, RuntimeValue)] = []
        roots.reserveCapacity(environment.entries.count)
        for entry in environment.entries {
            try renderer.budget.step()
            roots.append((entry.name, try renderer.systemRuntime(entry.value)))
        }
        renderer.setTemplateLoader(.exact(prepared.templates))
        do {
            let result = filters.isEmpty && replaced.isEmpty && !template.extensionProfile.hasCallbackTags
                ? try renderer.renderSynchronously(prepared.root, with: RuntimeVariables(roots))
                : try await renderer.render(prepared.root, with: RuntimeVariables(roots))
            try renderer.budget.output(result)
            try Task.checkCancellation()
            return result
        } catch { throw publicError(error) }
    }

    // One invocation-owned bundle for rendering and dependency inspection. Graph
    // admission is optional so the established U2 order/timing stays unchanged.
    internal func prepareExact(_ root: LiquidTemplateRegistry.Content, registry: LiquidTemplateRegistry,
                               syntaxMode: LiquidSyntaxMode, measuring: Bool,
                               analysisLimits: LiquidDependencyLimits? = nil,
                               extensionProfile: LiquidExtensionProfile? = nil,
                               captureReportSource: Bool = false) throws -> ExactTemplateBundle {
        try Task.checkCancellation()
        try limits.validate()
        if let analysisLimits {
            try analysisLimits.validate()
            // Root is separate. Comparing before adding one also admits Int.max safely.
            guard registry.count < analysisLimits.templates else {
                throw LiquidError.limitExceeded("dependencyTemplates")
            }
        }
        var nameRemaining = analysisLimits?.nameBytes
        var remaining = limits.sourceBytes
        try admitExactSource(root, remaining: &remaining)
        for entry in registry.entries {
            try Task.checkCancellation()
            if var budget = nameRemaining {
                var untilPoll = 0
                for _ in entry.name.utf8 {
                    if untilPoll == 0 { try Task.checkCancellation(); untilPoll = 64 }
                    guard budget > 0 else {
                        try Task.checkCancellation()
                        throw LiquidError.limitExceeded("dependencyNameBytes")
                    }
                    budget -= 1
                    untilPoll -= 1
                }
                nameRemaining = budget
            }
            try admitExactSource(entry.content, remaining: &remaining)
        }
        let sourceBytes = limits.sourceBytes - remaining
        if let profile = extensionProfile {
            func checkProfile(_ content: LiquidTemplateRegistry.Content) throws {
                if case .parsed(let template) = content,
                   (template.extensionProfile != profile || template.syntaxMode != syntaxMode) {
                    throw LiquidSystemError.incompatibleProfile
                }
            }
            try checkProfile(root)
            for entry in registry.entries { try Task.checkCancellation(); try checkProfile(entry.content) }
        }
        var preparation = ExactTemplatePreparation(limits: limits, syntaxMode: syntaxMode, measuring: measuring,
                                                   extensionProfile: extensionProfile, captureReportSource: captureReportSource)
        let template = try preparation.prepare(root, compilationSourceID: .root)
        let asts = try preparation.prepareEntries(registry.entries)
        // Raw constructors already validate their ASTs. Retained parsed inputs
        // must be checked under this invocation's current depth profile too.
        if case .parsed = root { try validateTemplate(template, limits: limits) }
        for entry in registry.entries {
            try Task.checkCancellation()
            if case .parsed(let value) = entry.content { try validateTemplate(value.ast, limits: limits) }
        }
        try Task.checkCancellation()
        return ExactTemplateBundle(root: template, templates: .init(registry: registry, asts: asts),
            sourceBytes: sourceBytes, parseDuration: preparation.parseDuration)
    }

    private func admitExactSource(_ content: LiquidTemplateRegistry.Content, remaining: inout Int) throws {
        let source: String
        switch content {
        case .raw(let value): source = value
        case .parsed(let value): source = value.source
        }
        // UTF-8 byte counts are O(1) for native strings; no per-byte walk.
        try Task.checkCancellation()
        let count = source.utf8.count
        guard count <= remaining else { throw LiquidError.limitExceeded("sourceBytes") }
        remaining -= count
    }

    @discardableResult
    private func checkSources(_ root: String, partials: some Sequence<String>) throws -> Int {
        try limits.validate()
        var remaining = limits.sourceBytes
        func admit(_ source: String) throws {
            let count = source.utf8.count
            guard count <= remaining else { throw LiquidError.limitExceeded("sourceBytes") }
            remaining -= count
        }
        try admit(root)
        for source in partials { try admit(source) }
        return limits.sourceBytes - remaining
    }

    private func admit(_ object: LiquidObject, budget: RuntimeBudget) throws {
        try Task.checkCancellation()
        var stack = object.entries.map { ($0.value, 1) }
        while let (value, depth) = stack.popLast() {
            // Admission is synchronous; checking every 64 values bounds the work
            // after a cancellation without a task lookup per value.
            if budget.remainingValues & 63 == 0 { try Task.checkCancellation() }
            guard budget.remainingValues > 0 else { throw LiquidError.limitExceeded("contextValues") }
            guard depth <= limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
            budget.remainingValues -= 1
            switch value {
            case .number(let number):
                guard number.isFinite else { throw LiquidError.invalidValue("Numbers must be finite") }
            case .array(let values): for child in values { stack.append((child, depth + 1)) }
            case .object(let object): for entry in object.entries { stack.append((entry.value, depth + 1)) }
            default: break
            }
        }
    }
}

// Invocation-local raw parsing only. Retained parsed ASTs are validated by the
// engine after all raw parses, before any renderer/context/filter is created.
internal struct ExactTemplatePreparation {
    let limits: LiquidLimits
    let syntaxMode: LiquidSyntaxMode
    let measuring: Bool
    let extensionProfile: LiquidExtensionProfile?
    let captureReportSource: Bool
    private(set) var parseDuration: Duration?

    init(limits: LiquidLimits, syntaxMode: LiquidSyntaxMode, measuring: Bool,
         extensionProfile: LiquidExtensionProfile? = nil, captureReportSource: Bool = false) {
        self.limits = limits; self.syntaxMode = syntaxMode; self.measuring = measuring
        self.extensionProfile = extensionProfile; self.captureReportSource = captureReportSource
    }

    mutating func prepare(_ content: LiquidTemplateRegistry.Content,
                          compilationSourceID: LiquidSourceID = .root) throws -> ASTNode {
        try Task.checkCancellation()
        switch content {
        case .parsed(let value): return value.ast
        case .raw(let source):
            let start = measuring ? ContinuousClock().now : nil
            let value = try LiquidTemplate(source, syntaxMode: syntaxMode,
                extensionProfile: extensionProfile ?? .standard, limits: limits,
                compilationSourceID: compilationSourceID)
            if let start {
                let elapsed = start.duration(to: ContinuousClock().now)
                parseDuration = parseDuration.map { $0 + elapsed } ?? elapsed
            }
            return value.ast
        }
    }

    mutating func prepareEntries<Entries: Collection>(_ entries: Entries) throws -> [ASTNode]
    where Entries.Element == LiquidTemplateRegistry.Entry {
        var asts: [ASTNode] = []
        asts.reserveCapacity(entries.count)
        for entry in entries {
            try Task.checkCancellation()
            do { asts.append(try prepare(entry.content, compilationSourceID: .partial(entry.name))) }
            catch let error as LiquidError {
                if captureReportSource, error.supportsCompilationSourceProjection {
                    throw ReportPartialSyntaxFailure(name: entry.name, error: error)
                }
                throw error
            }
        }
        try Task.checkCancellation()
        return asts
    }
}

// Retains declaration indexes; graph ranks are a separate invocation-local view.
internal struct ExactTemplateBundle: Sendable {
    let root: ASTNode
    let templates: PreparedExactTemplates
    let sourceBytes: Int
    let parseDuration: Duration?
}

extension LiquidEngine {
    /// Compiles an immutable template with this engine's existing limits.
    /// - Parameters:
    ///   - source: Original Liquid source retained by the template.
    ///   - syntaxMode: Parser policy applied during compilation.
    ///   - extensionProfile: Explicit grammar profile.
    /// - Returns: A reusable parsed template.
    /// - Throws: Syntax, limit, configuration or cancellation failures.
    public func compile(_ source: String, syntaxMode: LiquidSyntaxMode = .lax,
                        extensionProfile: LiquidExtensionProfile = .standard) throws -> LiquidTemplate {
        try LiquidTemplate(source, syntaxMode: syntaxMode, extensionProfile: extensionProfile, limits: limits)
    }

    /// Renders a parsed template with explicit composition, recovery and optional metrics.
    /// Unexpected application errors and cancellation propagate unchanged.
    /// - Parameters:
    ///   - template: Reusable root template using the standard extension profile.
    ///   - context: Explicit typed values admitted for this invocation.
    ///   - options: Composition, host roots, recovery policy and optional metrics.
    /// - Returns: Complete output, recovered diagnostics and requested metrics.
    /// - Throws: A structured Liquid failure, unchanged application error or cancellation.
    @concurrent public func renderReport(_ template: LiquidTemplate, context: LiquidObject = [:],
                             options: LiquidReportOptions = .init()) async throws -> LiquidRenderReport {
        try await renderReport(template, context: context, options: options,
                               observers: RenderObservers(origins: options.recordOrigins, reads: options.recordReads,
                                                          parts: options.recordParts).active)
    }

    /// Renders like ``renderReport(_:context:options:)`` and writes the output
    /// to a sink instead of returning it. See ``LiquidOutputSink`` for what the
    /// sink holds when a render fails after writing.
    /// - Parameters:
    ///   - template: Reusable root template using the standard extension profile.
    ///   - context: Explicit typed values admitted for this invocation.
    ///   - options: Composition, host roots, recovery policy and optional metrics.
    ///   - sink: Receives the output in order.
    /// - Returns: A report whose `output` is empty and whose `outputByteCount`
    ///   counts the bytes written; diagnostics, metrics and origins as usual.
    /// - Throws: A structured Liquid failure with ``LiquidOperationFailure/bytesWritten``,
    ///   an unchanged application or sink error, or cancellation.
    @concurrent public func renderReport(_ template: LiquidTemplate, context: LiquidObject = [:],
                             options: LiquidReportOptions = .init(),
                             into sink: some LiquidOutputSink) async throws -> LiquidRenderReport {
        try await renderReport(template, context: context, options: options,
                               observers: RenderObservers(origins: options.recordOrigins, sink: sink, reads: options.recordReads,
                                                          parts: options.recordParts).active)
    }

    private func renderReport(_ template: LiquidTemplate, context: LiquidObject,
                              options: LiquidReportOptions, observers: RenderObservers?) async throws -> LiquidRenderReport {
        try Task.checkCancellation()
        let profile = template.extensionProfile
        // Application profiles are admitted; the closed system profile needs a
        // resident environment, which the report route does not take.
        guard !profile.contains(.closedSystemV1) else {
            throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                message: "Closed system templates use renderReport(_:environment:registry:options:)", source: nil, resource: nil))
        }
        // Same rule as plain rendering: one render resolves filters once.
        func compatible(_ partial: LiquidExtensionProfile) -> Bool {
            partial == profile || (!partial.hasFilters && !profile.hasFilters && !partial.contains(.closedSystemV1))
        }
        if case .exactRegistry = options.composition, !options.hostObjects.isEmpty {
            throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                message: "Exact registry rendering does not admit host objects", source: nil, resource: nil))
        }
        do { try limits.validate() }
        catch let LiquidError.invalidValue(message) {
            throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                message: message, source: nil, resource: nil))
        }
        let recovering: Bool
        switch options.policy { case .fail: recovering = false; case .recover: recovering = true }
        let measurement = options.collectMetrics ? Measurement(start: ContinuousClock().now, parseDuration: nil) : nil
        do {
            let execution: (result: LiquidRenderResult, metrics: LiquidRenderMetrics?)
            switch options.composition {
            case .none:
                execution = try await perform(template, context: context, templates: [:], recovering: recovering,
                    measurement: measurement, locateFailures: !recovering, hostObjects: options.hostObjects, reportMode: true,
                    observers: observers)
            case .parsed(let partials):
                for partial in partials.values {
                    try Task.checkCancellation()
                    guard compatible(partial.extensionProfile) else {
                        throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                            message: "A parsed partial has an incompatible extension profile", source: nil, resource: nil))
                    }
                }
                execution = try await perform(template, context: context, templates: partials, recovering: recovering,
                    measurement: measurement, locateFailures: !recovering, hostObjects: options.hostObjects, reportMode: true,
                    observers: observers)
            case .lazySources(let sources, let resolver):
                execution = try await performSources(template, context: context, sources: sources, resolver: resolver,
                    recovering: recovering, locateFailures: !recovering, hostObjects: options.hostObjects,
                    measurement: measurement, reportMode: true, observers: observers)
            case .exactRegistry(let registry, let syntaxMode):
                for entry in registry.entries {
                    try Task.checkCancellation()
                    if case .parsed(let partial) = entry.content, !compatible(partial.extensionProfile) {
                        throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                            message: "A registry partial has an incompatible extension profile", source: nil, resource: nil))
                    }
                }
                execution = try await performExact(.parsed(template), context: context, registry: registry,
                    syntaxMode: syntaxMode, recovering: recovering, measuring: options.collectMetrics,
                    reportMode: true, measurementStart: measurement?.start, observers: observers)
            }
            try Task.checkCancellation()
            return LiquidRenderReport(output: execution.result.output, diagnostics: execution.result.reportIssues,
                                      metrics: execution.metrics, origins: execution.result.origins,
                                      outputByteCount: execution.result.outputByteCount, reads: execution.result.reads,
                                      parts: execution.result.parts)
        } catch {
            throw reportError(error)
        }
    }

    /// The public error of a failed report render.
    private func reportError(_ error: any Error) -> any Error {
        switch error {
        case let parsing as ReportPartialSyntaxFailure:
            guard let issue = parsing.projectedIssue else { return parsing.error }
            return LiquidOperationFailure(issue: issue)
        case let foreign as ForeignCallbackFailure: return foreign.underlying
        case is CancellationError: return CancellationError()
        case let failure as LiquidOperationFailure: return failure
        default:
            if let issue = reportKnownIssue(error, phase: .admission) { return LiquidOperationFailure(issue: issue) }
            return error
        }
    }
}

extension LiquidEngine {
    /// Renders a closed system template with a report: the same options as
    /// ``renderReport(_:context:options:)``, with the partials taken from the
    /// exact registry and the values from a resident environment.
    ///
    /// The root must use the closed system extension profile; registry entries
    /// follow the rules of ``render(_:environment:registry:)``. Origins, read
    /// sets, parts, metrics and the recovery policy work as on the other report
    /// routes; paths start at the environment's root names.
    /// - Parameters:
    ///   - template: Parsed root with the closed system profile.
    ///   - environment: Admitted resident values for this invocation.
    ///   - registry: Explicit exact-name partials with matching profiles.
    ///   - options: Recovery policy, metrics and recording. The composition must
    ///     be `.none` and host objects must be empty.
    /// - Returns: Complete output, recovered diagnostics and requested records.
    /// - Throws: ``LiquidSystemError`` for profile and availability failures, as
    ///   in ``render(_:environment:registry:)``; otherwise like
    ///   ``renderReport(_:context:options:)``.
    @concurrent public func renderReport(_ template: LiquidTemplate, environment: LiquidSystemEnvironment,
                                         registry: LiquidTemplateRegistry,
                                         options: LiquidReportOptions = .init()) async throws -> LiquidRenderReport {
        try await renderSystemReport(template, environment: environment, registry: registry, options: options,
                                     observers: RenderObservers(origins: options.recordOrigins, reads: options.recordReads,
                                                                parts: options.recordParts).active)
    }

    /// Renders like ``renderReport(_:environment:registry:options:)`` and writes
    /// the output to a sink instead of returning it. See ``LiquidOutputSink`` for
    /// what the sink holds when a render fails after writing.
    /// - Parameters:
    ///   - template: Parsed root with the closed system profile.
    ///   - environment: Admitted resident values for this invocation.
    ///   - registry: Explicit exact-name partials with matching profiles.
    ///   - options: Recovery policy, metrics and recording. The composition must
    ///     be `.none` and host objects must be empty.
    ///   - sink: Receives the output in order.
    /// - Returns: A report whose `output` is empty and whose `outputByteCount`
    ///   counts the bytes written.
    /// - Throws: Like ``renderReport(_:environment:registry:options:)``; a
    ///   ``LiquidOperationFailure`` carries ``LiquidOperationFailure/bytesWritten``.
    @concurrent public func renderReport(_ template: LiquidTemplate, environment: LiquidSystemEnvironment,
                                         registry: LiquidTemplateRegistry, options: LiquidReportOptions = .init(),
                                         into sink: some LiquidOutputSink) async throws -> LiquidRenderReport {
        try await renderSystemReport(template, environment: environment, registry: registry, options: options,
                                     observers: RenderObservers(origins: options.recordOrigins, sink: sink, reads: options.recordReads,
                                                                parts: options.recordParts).active)
    }

    private func renderSystemReport(_ template: LiquidTemplate, environment: LiquidSystemEnvironment,
                                    registry: LiquidTemplateRegistry, options: LiquidReportOptions,
                                    observers: RenderObservers?) async throws -> LiquidRenderReport {
        try Task.checkCancellation()
        guard template.extensionProfile.isClosedSystem else { throw LiquidSystemError.incompatibleProfile }
        guard case .none = options.composition else {
            throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                message: "Closed system report rendering takes its partials from the registry", source: nil, resource: nil))
        }
        guard options.hostObjects.isEmpty else {
            throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                message: "Closed system report rendering does not admit host objects", source: nil, resource: nil))
        }
        do { try limits.validate() }
        catch let LiquidError.invalidValue(message) {
            throw LiquidOperationFailure(issue: .init(code: .invalidConfiguration, phase: .admission,
                message: message, source: nil, resource: nil))
        }
        let recovering: Bool
        switch options.policy { case .fail: recovering = false; case .recover: recovering = true }
        let start = options.collectMetrics ? ContinuousClock().now : nil
        do {
            let prepared = try prepareExact(.parsed(template), registry: registry, syntaxMode: template.syntaxMode,
                                            measuring: options.collectMetrics, extensionProfile: template.extensionProfile,
                                            captureReportSource: true)
            let execution = try await perform(prepared.root, context: [:], syntaxMode: template.syntaxMode,
                loader: .exact(prepared.templates), sourceBytes: prepared.sourceBytes, recovering: recovering,
                measurement: start.map { Measurement(start: $0, parseDuration: prepared.parseDuration) },
                locateFailures: !recovering, reportMode: true, profile: template.extensionProfile,
                observers: observers, environment: environment)
            try Task.checkCancellation()
            return LiquidRenderReport(output: execution.result.output, diagnostics: execution.result.reportIssues,
                                      metrics: execution.metrics, origins: execution.result.origins,
                                      outputByteCount: execution.result.outputByteCount, reads: execution.result.reads,
                                      parts: execution.result.parts)
        } catch let error as LiquidSystemError {
            throw error
        } catch {
            throw reportError(error)
        }
    }
}
