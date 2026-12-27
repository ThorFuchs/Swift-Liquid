// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  Renderer.swift
//  LiquidRenderer
//
//

import Foundation

internal enum LoopControlSignal: Error {
    case breakLoop
    case continueLoop
    case breakLoopWithOutput(String)
    case continueLoopWithOutput(String)

    var partialOutput: String {
        switch self {
        case .breakLoopWithOutput(let output), .continueLoopWithOutput(let output): return output
        default: return ""
        }
    }
    func carrying(_ output: String) -> Self {
        switch self {
        case .continueLoop, .continueLoopWithOutput: return .continueLoopWithOutput(output)
        case .breakLoop, .breakLoopWithOutput: return .breakLoopWithOutput(output)
        }
    }
}

internal struct RendererConfiguration: Sendable {
    internal let autoEscape: Bool

    internal let strictMode: Bool

    internal let maxNestingDepth: Int

    internal let maxLoopIterations: Int


    internal init(
        autoEscape: Bool = false,
        strictMode: Bool = false,
        maxNestingDepth: Int = 100,
        maxLoopIterations: Int = 1_000_000,
    ) {
        self.autoEscape = autoEscape
        self.strictMode = strictMode
        self.maxNestingDepth = maxNestingDepth
        self.maxLoopIterations = maxLoopIterations
    }

    internal static let `default` = RendererConfiguration()

    internal static let secure = RendererConfiguration(
        autoEscape: true,
        strictMode: true,
        maxNestingDepth: 50,
        maxLoopIterations: 100_000
    )
}

internal final class Renderer {
    // MARK: - Properties

    internal let budget: RuntimeBudget
    internal let recoveryEnabled: Bool
    internal let locateFailures: Bool
    internal let reportMode: Bool
    internal var reportIssues: [LiquidIssue] = []
    internal var firstReportIssue: LiquidIssue?
    internal var observedFailure = false
    internal var firstFailure: LiquidDiagnostic?
    internal let referenceTime: Date
    internal var diagnostics: [LiquidDiagnostic] = []
    internal var lastIfChanged: String?
    internal var context: RenderingContext
    // Ruby Liquid counts local scopes separately from isolated render contexts.
    internal var liquidBaseScopeDepth = 0
    internal var liquidLocalScopeDepth = 1
    internal var isolatedRenderDepth = 0

    internal func enterLiquidScope() throws {
        try Task.checkCancellation()
        guard liquidBaseScopeDepth + liquidLocalScopeDepth < 100 else {
            throw RenderError.custom("Nesting too deep")
        }
        liquidLocalScopeDepth += 1
    }

    internal func enterLiquidIsolatedScope() throws -> (Int, Int) {
        try Task.checkCancellation()
        guard liquidBaseScopeDepth + liquidLocalScopeDepth <= 100 else {
            throw RenderError.custom("Nesting too deep")
        }
        let saved = (liquidBaseScopeDepth, liquidLocalScopeDepth)
        liquidBaseScopeDepth += 1
        liquidLocalScopeDepth = 1
        return saved
    }

    internal let configuration: RendererConfiguration

    internal let autoEscapeEnabled: Bool

    internal let customFilters: [ScalarKey: LiquidFilter]
    /// Standard filter spellings that a filter in `customFilters` replaces (ADR 0004).
    internal let replacedStandardFilters: Set<ScalarKey>
    internal let systemContextEnabled: Bool
    internal let hostContextEnabled: Bool
    internal var boxedStringContextEnabled = false
    internal var hostSequenceContextEnabled = false
    internal var hostNodeContextEnabled = false
    internal var hostOpaqueContextEnabled = false


    internal var templateLoader: TemplateLoader?


    internal var rootTemplatePath: String?

    internal var templatePathStack: [String]
    internal var diagnosticTemplateNameStack: [String] = []
    internal var parsedPartialSources: [String: ASTNode] = [:]
    /// Block fills of the layouts and embeds being rendered (ADR 0005).
    internal var layoutFrames: [LayoutFrame] = []
    /// Records parts for a report (ADR 0006); nil on every other render.
    internal var partRecorder: PartRecorder?
    /// Above zero while rendering output that is not passed on unchanged
    /// (capture, ifchanged, application tags, block.super), where parts are refused.
    internal var partBarrier: Int = 0
    /// Syntax mode and profile of the rendered template, reported to filters
    /// through `LiquidFilterContext` and used for the expressions they prepare.
    internal var filterSyntaxMode: LiquidSyntaxMode = .lax
    internal var filterProfile: LiquidExtensionProfile = .standard
    /// Expressions prepared by context filters during this render, by kind and source.
    internal var preparedFilterExpressions: [String: LiquidExpression] = [:]
    /// Records output origins for a report; nil on every other render. Its
    /// hooks live on the async path only (`// sync:` lines drop them).
    internal var origins: OriginRecorder?
    /// True while origins are recorded: every node then renders through
    /// `renderNode`, so fast paths that bypass it step aside.
    internal private(set) var observing = false
    /// Receives root-level output pieces when a report renders into a sink.
    internal var sinkWriter: SinkWriter?

    internal func recordOrigins(_ recorder: OriginRecorder) {
        origins = recorder
        observing = true
        context.tracksOrigins = true
    }








    // MARK: - Initialization

    internal init(configuration: RendererConfiguration = .default, limits: LiquidLimits = .default,
                  recoveryEnabled: Bool = false, locateFailures: Bool = false, referenceTime: Date = Date(), filters: [ScalarKey: LiquidFilter] = [:],
                  replacedStandardFilters: Set<ScalarKey> = [],
                  systemContextEnabled: Bool = false, hostContextEnabled: Bool = false, reportMode: Bool = false) {
        self.referenceTime = referenceTime
        self.recoveryEnabled = recoveryEnabled
        self.locateFailures = locateFailures
        self.reportMode = reportMode
        self.budget = RuntimeBudget(limits)
        self.context = RenderingContext()
        self.configuration = configuration
        self.autoEscapeEnabled = configuration.autoEscape
        self.customFilters = filters
        self.replacedStandardFilters = replacedStandardFilters
        self.systemContextEnabled = systemContextEnabled
        self.hostContextEnabled = hostContextEnabled
        self.templateLoader = nil
        self.rootTemplatePath = nil
        self.templatePathStack = []
        // Set up debug context in RenderingContext
    }

    internal func setTemplateLoader(_ loader: TemplateLoader?, rootTemplatePath: String? = nil) {
        self.templateLoader = loader
        self.rootTemplatePath = rootTemplatePath
        resetTemplatePathStack()
    }





    // MARK: - Public Interface

    /// Renders on the generated synchronous path (Scripts/generate_sync_renderer.py).
    /// Only valid when no host object is present and no custom filter can be
    /// reached; LiquidEngine decides that before it calls this.
    internal func renderSynchronously(_ node: borrowing ASTNode, with variables: RuntimeVariables = [:]) throws -> String {
        budget.cancellationMask = 63
        return try render(node, with: variables)
    }

    /// Stands in for a real suspension point in the synchronous copies. It is
    /// unreachable when LiquidEngine chose the synchronous path correctly.
    internal func synchronousPathReachedSuspension<T>(_ suspendedWork: Any...) throws -> T {
        assertionFailure("synchronous render path reached a suspension point")
        throw RenderError.custom("Internal error: synchronous render reached a suspension point")
    }

    internal func render(_ node: borrowing ASTNode, with variables: RuntimeVariables = [:]) async throws -> String {
        context.setVariables(variables)
        resetTemplatePathStack()
        if sinkWriter != nil, case .template = copy node { sinkWriter?.rootArmed = true } // sync:
        do {
            if !hostContextEnabled, !observing, sinkWriter == nil, let output = try renderImmediateTemplate(node) { return output } // sync: if !hostContextEnabled, !observing, let output = try renderImmediateTemplate(node) { return output }
            return try await renderNode(node)
        }
        catch let signal as LoopControlSignal {
            return signal.partialOutput
        }
    }



}

// MARK: - Rendering Context

// A self value is a live, invocation-owned view of its originating render scope.
// The weak edge avoids a cycle when the template stores self in that same scope.
internal final class RuntimeSelfScope {
    var hostInputs: RuntimeVariables = [:]
    var variables: RuntimeVariables = [:]
    var scopes: [RuntimeVariables] = []
    var currentScope: RuntimeVariables?
    // increment/decrement values are Liquid integers; loop and cycle positions are
    // stored in the same namespace and narrowed where they are used.
    var counters: [String: Int64] = [:]
    // Origins of the values above, kept in lockstep only while a report
    // records output origins (RenderingContext.tracksOrigins).
    var origins = OriginFrames()

    func lookup(_ name: String) -> RuntimeValue? {
        if let value = currentScope?[name] { return value }
        for scope in scopes.reversed() {
            if let value = scope[name] { return value }
        }
        if let value = variables[name] { return value }
        if let value = counters[name] { return .integer(value) }
        if let value = hostInputs[name], !(name == "self" && value.isNull) { return value }
        if name == "self" { return .runtimeSelf(RuntimeSelf(scope: self)) }
        return nil
    }
}

internal final class RuntimeSelf {
    weak var scope: RuntimeSelfScope?
    init(scope: RuntimeSelfScope) { self.scope = scope }
    func lookup(_ name: String) -> RuntimeValue? { scope?.lookup(name) }
}

internal final class RenderingContext {
    internal struct VariableSnapshot {
        let name: String
        let storedValue: RuntimeValue?
        let existed: Bool
        let usedLocalScope: Bool
        var origin: ValueOrigin? = nil
    }

    // MARK: Origin tracking (only while a report records output origins)

    /// True while a report records output origins. Every write below then also
    /// records the written value's origin in the parallel frames.
    var tracksOrigins = false
    /// The origin of the next value written by `setVariable`/`setRootVariable`.
    var pendingOrigin: ValueOrigin?
    /// Origins of the entries of the next nonempty pushed or isolated scope.
    var pendingScopeOrigins: [String: ValueOrigin]?

    private static func defaultOrigin(_ name: String) -> ValueOrigin {
        // Loop records and engine flags are engine values, not inputs.
        name == "forloop" || name == "tablerowloop" || name.hasPrefix("__") ? .none : .unknown([])
    }

    private func takeOrigin(_ name: String) -> ValueOrigin {
        if let origin = pendingOrigin { pendingOrigin = nil; return origin }
        return Self.defaultOrigin(name)
    }

    private func takeScopeOrigins(_ scope: RuntimeVariables) -> [String: ValueOrigin] {
        let staged = pendingScopeOrigins ?? [:]
        pendingScopeOrigins = nil
        var frame: [String: ValueOrigin] = [:]
        for entry in scope { frame[entry.key] = staged[entry.key] ?? Self.defaultOrigin(entry.key) }
        return frame
    }

    /// The origin of a variable's current value, following `lookup`'s order.
    func origin(ofVariable name: String) -> ValueOrigin {
        let scope = selfScope
        if scope.currentScope?[name] != nil { return scope.origins.current?[name] ?? .unknown([]) }
        var index = scope.scopes.count - 1
        while index >= 0 {
            if scope.scopes[index][name] != nil {
                return index < scope.origins.scopes.count ? scope.origins.scopes[index][name] ?? .unknown([]) : .unknown([])
            }
            index -= 1
        }
        if scope.variables[name] != nil { return scope.origins.variables[name] ?? .unknown([]) }
        if scope.counters[name] != nil { return .none }
        if let value = scope.hostInputs[name], !(name == "self" && value.isNull) { return .path(LiquidFieldPath(name)) }
        if name == "self" { return .unknown([]) }
        return .path(LiquidFieldPath(name))
    }

    private enum PathComponent {
        case size
        case first
        case last
        case index(Int)
        case key(String)
    }

    private struct CachedVariablePath {
        let baseName: String
        let components: [PathComponent]
    }

    // Admitted once at render entry, then shared read-only by every partial.
    // Liquid assignments remain in separate invocation-owned scope overlays.
    // The forwarding properties yield in place (_modify), so assigning into a
    // scope mutates its dictionary instead of copying it on every write.
    private var selfScope = RuntimeSelfScope()
    private var hostInputs: RuntimeVariables { get { selfScope.hostInputs } set { selfScope.hostInputs = newValue } _modify { yield &selfScope.hostInputs } }
    private var variables: RuntimeVariables { get { selfScope.variables } set { selfScope.variables = newValue } _modify { yield &selfScope.variables } }
    private var scopes: [RuntimeVariables] { get { selfScope.scopes } set { selfScope.scopes = newValue } _modify { yield &selfScope.scopes } }
    private var currentScope: RuntimeVariables? { get { selfScope.currentScope } set { selfScope.currentScope = newValue } _modify { yield &selfScope.currentScope } }
    private var variablePathCache: [ScalarKey: CachedVariablePath] = [:]
    private var loopDepth: Int = 0
    private var counters: [String: Int64] { get { selfScope.counters } set { selfScope.counters = newValue } _modify { yield &selfScope.counters } }
    private var cycleCounters: [ObjectIdentifier: Int] = [:]


    func setVariables(
        _ vars: RuntimeVariables
    ) {
        hostInputs = vars
        variables = [:]
        if tracksOrigins { selfScope.origins = OriginFrames() }
        if !scopes.isEmpty {
            scopes.removeAll(keepingCapacity: true)
        }
        currentScope = nil
        loopDepth = 0
        cycleCounters.removeAll(keepingCapacity: true)
        if !counters.isEmpty {
            counters.removeAll(keepingCapacity: true)
        }



    }

    func getVariable(_ name: String) -> RuntimeValue? {
        let value: RuntimeValue?

        if let path = cachedVariablePath(for: name) {
            switch path.components.count {
            case 0:
                value = lookupValue(named: path.baseName)
            case 1:
                if let baseValue = lookupValue(named: path.baseName) {
                    value = resolveSingleComponent(path.components[0], from: baseValue)
                } else {
                    value = nil
                }
            default:
                var currentValue = lookupValue(named: path.baseName)
                for component in path.components {
                    guard let resolved = currentValue else {
                        currentValue = nil
                        break
                    }
                    currentValue = resolve(component, from: resolved)
                }
                value = currentValue
            }
        } else {
            value = lookupValue(named: name)
        }

        return value
    }

    func setVariable(_ name: String, value: RuntimeValue) {
        assertLiquidIntegerDomain(value, name)
        if currentScope != nil {
            currentScope?[name] = value
            if tracksOrigins { selfScope.origins.current?[name] = takeOrigin(name) }
        } else {
            variables[name] = value
            if tracksOrigins { selfScope.origins.variables[name] = takeOrigin(name) }
        }

    }

    func setRootVariable(_ name: String, value: RuntimeValue) {
        variables[name] = value
        if tracksOrigins { selfScope.origins.variables[name] = takeOrigin(name) }
    }

    func getCounter(_ name: String) -> Int64? {
        return counters[name]
    }

    func setCounter(_ name: String, value: Int64) {
        counters[name] = value
    }

    func getCycleCounter(_ site: CycleSiteIdentity) -> Int? {
        cycleCounters[ObjectIdentifier(site)]
    }

    func setCycleCounter(_ site: CycleSiteIdentity, value: Int) {
        cycleCounters[ObjectIdentifier(site)] = value
    }


    func pushScope(_ scope: RuntimeVariables = [:]) {
        if tracksOrigins {
            if currentScope != nil { selfScope.origins.scopes.append(selfScope.origins.current ?? [:]) }
            selfScope.origins.current = scope.isEmpty ? [:] : takeScopeOrigins(scope)
        }
        if let currentScope {
            scopes.append(currentScope)
        }
        currentScope = scope
    }

    func popScope() {
        if tracksOrigins {
            selfScope.origins.current = scopes.isEmpty ? nil : (selfScope.origins.scopes.popLast() ?? [:])
        }
        currentScope = scopes.popLast()
    }

    var isInsideLoop: Bool {
        loopDepth > 0
    }

    func enterLoop() {
        loopDepth += 1
    }

    func leaveLoop() {
        if loopDepth > 0 {
            loopDepth -= 1
        }
    }

    internal func snapshotVariables(named names: [String]) -> [VariableSnapshot] {
        let useLocalScope = currentScope != nil

        return names.map { name in
            if useLocalScope {
                let storedValue = currentScope?[name]
                return VariableSnapshot(
                    name: name,
                    storedValue: storedValue,
                    existed: storedValue != nil,
                    usedLocalScope: true,
                    origin: tracksOrigins ? selfScope.origins.current?[name] : nil
                )
            }

            let storedValue = variables[name]
            return VariableSnapshot(
                name: name,
                storedValue: storedValue,
                existed: storedValue != nil,
                usedLocalScope: false,
                origin: tracksOrigins ? selfScope.origins.variables[name] : nil
            )
        }
    }

    internal func restoreVariables(_ snapshots: [VariableSnapshot]) {
        for snapshot in snapshots {
            if snapshot.usedLocalScope, currentScope != nil {
                if snapshot.existed {
                    currentScope?[snapshot.name] = snapshot.storedValue
                } else {
                    currentScope?.removeValue(forKey: snapshot.name)
                }
                if tracksOrigins { selfScope.origins.current?[snapshot.name] = snapshot.existed ? snapshot.origin ?? .unknown([]) : nil }
            } else if snapshot.existed {
                variables[snapshot.name] = snapshot.storedValue
                if tracksOrigins { selfScope.origins.variables[snapshot.name] = snapshot.origin ?? .unknown([]) }
            } else {
                variables.removeValue(forKey: snapshot.name)
                if tracksOrigins { selfScope.origins.variables[snapshot.name] = nil }
            }
        }
    }



    static func isStaticallyBlankBlock(_ nodes: [ASTNode]) -> Bool {
        for node in nodes {
            switch node {
            case .text(let text, _):
                if !text.string.allSatisfy(\.isWhitespace) { return false }
            case .assign, .comment, .increment, .decrement, .capture:
                continue
            case .if(_, let thenNodes, let elsifBranches, let elseNodes, _):
                if !isStaticallyBlankBlock(thenNodes) { return false }
                for (_, branchNodes, _) in elsifBranches {
                    if !isStaticallyBlankBlock(branchNodes) { return false }
                }
                if let elseNodes, !isStaticallyBlankBlock(elseNodes) { return false }
            case .unless(_, let thenNodes, let elseNodes, _):
                if !isStaticallyBlankBlock(thenNodes) { return false }
                if let elseNodes, !isStaticallyBlankBlock(elseNodes) { return false }
            case .case(_, let branches, _):
                for branch in branches { if !isStaticallyBlankBlock(branch.body) { return false } }
            case .for(_, _, let body, let empty, _):
                if !isStaticallyBlankBlock(body) { return false }
                if let empty, !isStaticallyBlankBlock(empty) { return false }
            case .liquid(let body):
                if !isStaticallyBlankBlock(body) { return false }
            case .output, .echo, .raw:
                return false
            default:
                return false
            }
        }
        return true
    }





    struct SavedState {
        let selfScope: RuntimeSelfScope
        let cycleCounters: [ObjectIdentifier: Int]
        let loopDepth: Int
    }

    func saveState() -> SavedState {
        SavedState(selfScope: selfScope, cycleCounters: cycleCounters, loopDepth: loopDepth)
    }

    func restoreState(_ state: SavedState) {
        selfScope = state.selfScope
        cycleCounters = state.cycleCounters
        loopDepth = state.loopDepth
    }

    func isolateScope(with bindings: RuntimeVariables) {
        let next = RuntimeSelfScope()
        next.hostInputs = hostInputs
        next.variables = bindings
        if tracksOrigins { next.origins.variables = takeScopeOrigins(bindings) }
        selfScope = next
        loopDepth = 0
        cycleCounters.removeAll(keepingCapacity: true)
    }












    func getLiteralVariable(_ name: String) -> RuntimeValue? { lookupValue(named: name) }

    private func lookupValue(named name: String) -> RuntimeValue? {
        selfScope.lookup(name)
    }









    private enum StaticPathLookup {
        case notStatic
        case resolved(RuntimeValue?)
    }

    /// Resolves a dotted access chain such as `row.price` or `site.posts.first`
    /// straight from the expression tree.
    ///
    /// The result is the same as `getVariable(expression.staticVariablePath)`,
    /// but it neither builds the dotted string nor splits and hashes it again on
    /// every evaluation. It returns `nil` when the expression is not a static
    /// path (bracket lookups with dynamic keys, `[...]` indirection, base names
    /// that contain a dot); the caller then keeps using the general path.
    func getStaticPathVariable(_ expression: LiquidExpression) -> RuntimeValue?? {
        switch staticPathValue(expression, outermost: true) {
        case .notStatic: return nil
        case .resolved(let value): return .some(value)
        }
    }

    private func staticPathValue(_ expression: LiquidExpression, outermost: Bool) -> StaticPathLookup {
        guard case .access(let inner, let key, let command) = expression,
              let component = Self.staticPathComponent(key: key, command: command) else {
            return .notStatic
        }
        if case .variable(let name) = inner {
            let base = name.string
            guard !base.isEmpty, !base.utf8.contains(UInt8(ascii: ".")) else { return .notStatic }
            guard let baseValue = lookupValue(named: base) else { return .resolved(nil) }
            return .resolved(outermost ? resolveSingleComponent(component, from: baseValue) : resolve(component, from: baseValue))
        }
        switch staticPathValue(inner, outermost: false) {
        case .notStatic: return .notStatic
        case .resolved(let value):
            guard let value else { return .resolved(nil) }
            return .resolved(resolve(component, from: value))
        }
    }

    /// Mirrors `LiquidExpression.staticVariablePathComponents` followed by
    /// `makeCachedVariablePath`, without the string round trip.
    private static func staticPathComponent(key: LiquidExpression, command: Bool) -> PathComponent? {
        switch key {
        case .literal(.string(let keyName)):
            let isSize = keyName.equals("size"), isFirst = keyName.equals("first"), isLast = keyName.equals("last")
            // Bracket lookup does not invoke range commands.
            if !command, isSize || isFirst || isLast { return nil }
            if isSize { return .size }
            if isFirst { return .first }
            if isLast { return .last }
            let utf8 = keyName.string.utf8
            guard let lead = utf8.first, !utf8.contains(UInt8(ascii: ".")) else { return nil }
            // The dotted decoder interprets any Int-representable component as an index.
            if lead == UInt8(ascii: "+") || lead == UInt8(ascii: "-") || (lead >= UInt8(ascii: "0") && lead <= UInt8(ascii: "9")),
               Int(keyName.string) != nil {
                return nil
            }
            return .key(keyName.string)
        case .literal(.number(let number, _)):
            guard number.rounded(.towardZero) == number, number >= 0, let integer = Int(exactly: number) else { return nil }
            return .index(integer)
        default:
            return nil
        }
    }

    private func cachedVariablePath(for name: String) -> CachedVariablePath? {
        if let cached = variablePathCache[ScalarKey(name)] {
            return cached
        }

        guard name.utf8.contains(UInt8(ascii: ".")) else {
            return nil
        }

        let rawComponents = name.split(separator: ".")
        guard let first = rawComponents.first else {
            return nil
        }

        let cached = makeCachedVariablePath(
            baseName: String(first),
            components: rawComponents.dropFirst()
        )
        if variablePathCache.count > 512 {
            variablePathCache.removeAll(keepingCapacity: true)
        }
        variablePathCache[ScalarKey(name)] = cached
        return cached
    }



    @inline(__always)
    private func makeCachedVariablePath<S: Sequence>(
        baseName: String,
        components: S
    ) -> CachedVariablePath where S.Element: StringProtocol {
        var parsedComponents: [PathComponent] = []
        let rawComponents = Array(components)
        parsedComponents.reserveCapacity(rawComponents.count)

        for rawComponent in rawComponents {
            switch rawComponent {
            case "size":
                parsedComponents.append(.size)
            case "first":
                parsedComponents.append(.first)
            case "last":
                parsedComponents.append(.last)
            default:
                if let index = Int(rawComponent) {
                    parsedComponents.append(.index(index))
                } else {
                    parsedComponents.append(.key(String(rawComponent)))
                }
            }
        }

        return CachedVariablePath(
            baseName: baseName,
            components: parsedComponents
        )
    }

    /// Resolves the only component of a one-step path such as `post.title`.
    /// One-step paths keep Ruby's extra rules for `first`/`last` on objects
    /// and strings; longer chains use `resolve(_:from:)` for every step.
    ///
    private func resolveSingleComponent(_ component: PathComponent, from baseValue: RuntimeValue) -> RuntimeValue? {
        if baseValue.isSelf { return resolve(component, from: baseValue) }
        switch component {
        case .size:
            return runtimeSizeProperty(baseValue)
        case .first:
            if let range = baseValue.rangeValue { return range.commandValue(for: "first").map(RuntimeValue.integer) }
            if let ordered = baseValue.objectValue {
                if let v = ordered["first"] { return v }
                guard !ordered.isEmpty else { return nil }
                let first = ordered.elements[0]
                return .array([.string(first.key), first.value])
            }
            if let dict = baseValue.recordValue, let v = dict["first"] { return v }
            if let string = baseValue.stringValue { return string.unicodeScalars.first.map { .string(String($0)) } }
            if let array = baseValue.arrayValue, !array.isEmpty { return array[0] }
            return nil
        case .last:
            if let range = baseValue.rangeValue { return range.commandValue(for: "last").map(RuntimeValue.integer) }
            if let ordered = baseValue.objectValue { return ordered["last"] }
            if let dict = baseValue.recordValue, let v = dict["last"] { return v }
            if let string = baseValue.stringValue { return string.unicodeScalars.last.map { .string(String($0)) } }
            if let array = baseValue.arrayValue, !array.isEmpty { return array[array.count - 1] }
            return nil
        case .index(let index):
            if let array = baseValue.arrayValue, index >= 0 && index < array.count { return array[index] }
            return nil
        case .key(let key):
            if let ordered = baseValue.objectValue {
                // Check for special properties first, then dict key
                if let v = ordered[key] { return v }
                if key == "first", !ordered.isEmpty {
                    let first = ordered.elements[0]
                    return .array([.string(first.key), first.value])
                }
                if key == "last", !ordered.isEmpty {
                    let lastPair = ordered.elements[ordered.count - 1]
                    return .array([.string(lastPair.key), lastPair.value])
                }
                return nil
            }
            if let dictionary = baseValue.recordValue { return dictionary[key] }
            return resolve(component, from: baseValue)
        }
    }


    private func resolve(_ component: PathComponent, from value: RuntimeValue) -> RuntimeValue? {
        // A cached path must never reflect on an explicitly registered host object.
        if value.isHostObject { return nil }
        if let selfValue = value.selfValue {
            switch component {
            case .size: return selfValue.lookup("size")
            case .first: return selfValue.lookup("first")
            case .last: return selfValue.lookup("last")
            case .index(let index): return selfValue.lookup(String(index))
            case .key(let key): return selfValue.lookup(key)
            }
        }
        switch component {
        case .size:
            return runtimeSizeProperty(value)

        case .first:
            if let range = value.rangeValue { return range.commandValue(for: "first").map(RuntimeValue.integer) }
            if let ordered = value.objectValue {
                if let val = ordered["first"] { return val }
            } else if let dict = value.recordValue, let val = dict["first"] {
                // Dictionary key "first" takes priority (e.g., forloop.first)
                return val
            }
            if let array = value.arrayValue, !array.isEmpty {
                return array[0]
            }
            return nil

        case .last:
            if let range = value.rangeValue { return range.commandValue(for: "last").map(RuntimeValue.integer) }
            if let ordered = value.objectValue {
                if let val = ordered["last"] { return val }
            } else if let dict = value.recordValue, let val = dict["last"] {
                // Dictionary key "last" takes priority (e.g., forloop.last)
                return val
            }
            if let array = value.arrayValue, !array.isEmpty {
                return array[array.count - 1]
            }
            return nil

        case .index(let index):
            if let array = value.arrayValue, index >= 0 && index < array.count {
                return array[index]
            }
            return nil

        case .key(let key):
            if let ordered = value.objectValue {
                return ordered[key]
            }
            if let dictionary = value.recordValue {
                return dictionary[key]
            }


            return value.reflectedChild(key)
        }
    }



}

// MARK: - Async Extensions

extension Sequence {
    func asyncMap<T>(_ transform: (Element) async throws -> T) async rethrows -> [T] {
        var results: [T] = []
        for element in self {
            results.append(try await transform(element))
        }
        return results
    }
}

// MARK: - Generated synchronous variants
// Generated by Scripts/generate_sync_renderer.py from the async functions
// above. Do not edit by hand: change the async original and rerun the script.

extension Renderer {
    internal func render(_ node: borrowing ASTNode, with variables: RuntimeVariables = [:]) throws -> String {
        context.setVariables(variables)
        resetTemplatePathStack()
        do {
            if !hostContextEnabled, !observing, let output = try renderImmediateTemplate(node) { return output }
            return try renderNode(node)
        }
        catch let signal as LoopControlSignal {
            return signal.partialOutput
        }
    }
}

extension Sequence {
    func asyncMap<T>(_ transform: (Element) throws -> T) rethrows -> [T] {
        var results: [T] = []
        for element in self {
            results.append(try transform(element))
        }
        return results
    }
}
