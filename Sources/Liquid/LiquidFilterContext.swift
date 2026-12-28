// SPDX-License-Identifier: Apache-2.0
//
// The context a contextual filter receives (ADR 0004, issue #85).
//
// This file is outside Sources/Liquid/Rendering on purpose: custom filters run
// only on the asynchronous render path, so the generated synchronous copy
// never needs this code.

import Foundation

/// What a contextual filter can see of the render that calls it.
///
/// A context reads the template scope through the same value bridge and budget
/// as filter arguments, and evaluates Liquid expressions given as strings. It
/// cannot change the scope. It is valid only during the filter call; using it
/// afterwards throws. It is not `Sendable`: keep it inside the call.
public final class LiquidFilterContext {
    /// The fixed time used by `date: "now"` in this render. Reading it marks
    /// a recorded read set as depending on the reference time.
    public var referenceTime: Date {
        renderer?.origins?.reads?.readsReferenceTime = true
        return fixedReferenceTime
    }
    private let fixedReferenceTime: Date
    /// The limits of this render; reads and evaluation share its budget.
    public let limits: LiquidLimits
    /// The syntax mode of the rendered template; prepared expressions use it.
    public let syntaxMode: LiquidSyntaxMode
    /// The extension profile of the rendered template.
    public let extensionProfile: LiquidExtensionProfile
    /// The name of the template being rendered: the current partial, or the
    /// root template's name when it has one. Nil for an unnamed root.
    public let templateName: String?
    /// True while output origins are recorded for this render.
    public let isRecordingOrigins: Bool
    /// The origin of the filter input; `.unknown` when not recorded or not
    /// established.
    public let inputOrigin: LiquidValueOrigin
    /// The origins of the arguments, positional then named, in source order;
    /// empty when origins are not recorded.
    public let argumentOrigins: [LiquidValueOrigin]

    private var renderer: Renderer?

    init(renderer: Renderer, origins: (input: LiquidValueOrigin, arguments: [LiquidValueOrigin])?) {
        self.renderer = renderer
        fixedReferenceTime = renderer.referenceTime
        limits = renderer.budget.limits
        syntaxMode = renderer.filterSyntaxMode
        extensionProfile = renderer.filterProfile
        templateName = renderer.diagnosticTemplateNameStack.last ?? renderer.rootTemplatePath
        isRecordingOrigins = origins != nil
        inputOrigin = origins?.input ?? .unknown
        argumentOrigins = origins?.arguments ?? []
    }

    func invalidate() { renderer = nil }

    private func activeRenderer() throws -> Renderer {
        guard let renderer else {
            throw LiquidError.invalidValue("A filter context was used after its filter call returned")
        }
        try Task.checkCancellation()
        return renderer
    }

    /// Reads a value from the template scope, as `{{ path }}` would.
    /// - Parameter path: A path without dynamic steps.
    /// - Returns: The value, or `.null` when nothing is there.
    /// - Throws: `LiquidCallbackFailure` for a dynamic step; limit and
    ///   cancellation errors.
    nonisolated(nonsending) public func value(at path: LiquidFieldPath) async throws -> LiquidValue {
        let renderer = try activeRenderer()
        var expression = LiquidExpression.variable(InlineString(path.root))
        for step in path.steps {
            switch step {
            case .key(let key): expression = .access(expr: expression, key: .literal(.string(InlineString(key))))
            case .index(let index): expression = .access(expr: expression, key: .literal(.integer(index)))
            case .dynamic: throw LiquidCallbackFailure("cannot read '\(path)': it has a dynamic step")
            }
        }
        return try await renderer.evaluateForFilterContext(expression, binding: [:], condition: false)
    }

    /// Reads a value from the template scope by root name and keys.
    /// - Parameter path: The root name followed by object keys.
    /// - Returns: The value, or `.null` when nothing is there.
    /// - Throws: `LiquidCallbackFailure` for an empty path; limit and cancellation errors.
    nonisolated(nonsending) public func value(at path: [String]) async throws -> LiquidValue {
        guard let root = path.first else { throw LiquidCallbackFailure("cannot read an empty path") }
        return try await value(at: LiquidFieldPath(root, steps: path.dropFirst().map { .key($0) }))
    }

    /// Prepares a value expression, such as `item.date | date: "%Y"`.
    ///
    /// Expressions are parsed with the template's syntax mode and profile, once
    /// per render for each source text.
    /// - Parameter source: The expression, as it would appear inside `{{ }}`.
    /// - Returns: The prepared expression.
    /// - Throws: `LiquidCallbackFailure` when the source is not one expression.
    public func prepareExpression(_ source: String) throws -> LiquidPreparedExpression {
        try activeRenderer().prepareFilterExpression(source, condition: false)
    }

    /// Prepares a condition, such as `item.year > 2000 and item.draft != true`.
    /// - Parameter source: The condition, as it would appear in `{% if %}`.
    /// - Returns: The prepared condition; evaluating it yields `.bool`.
    /// - Throws: `LiquidCallbackFailure` when the source is not one condition.
    public func prepareCondition(_ source: String) throws -> LiquidPreparedExpression {
        try activeRenderer().prepareFilterExpression(source, condition: true)
    }

    /// Evaluates a prepared expression against the template scope plus bindings.
    ///
    /// Bindings shadow scope variables for this evaluation only. Evaluation
    /// shares the render budget and cancellation and cannot change the scope.
    /// - Parameters:
    ///   - expression: A prepared expression or condition.
    ///   - binding: Extra variables, such as the current item.
    /// - Returns: The value; `.bool` for a condition.
    /// - Throws: Rendering, limit and cancellation errors.
    nonisolated(nonsending) public func evaluate(_ expression: LiquidPreparedExpression, binding: LiquidObject = [:]) async throws -> LiquidValue {
        let renderer = try activeRenderer()
        return try await renderer.evaluateForFilterContext(expression.expression, binding: binding,
                                                            condition: expression.isCondition)
    }
}

@available(*, unavailable)
extension LiquidFilterContext: Sendable {}

/// A Liquid expression or condition prepared by a filter context.
public struct LiquidPreparedExpression: Sendable {
    /// The source text it was prepared from.
    public let source: String
    /// True for a condition, which evaluates to `.bool`.
    public let isCondition: Bool
    internal let expression: LiquidExpression
}

extension Renderer {
    /// Calls an application filter, with a context only for contextual filters.
    func invokeCustomFilter(_ filter: LiquidFilter, syntax: Filter, input: LiquidValue,
                            arguments: [LiquidValue], named: [LiquidObject.Entry]) async throws -> LiquidFilterResult {
        guard filter.usesContext else { return try await filter.resolve(input, arguments, LiquidObject(named), nil) }
        let context = LiquidFilterContext(renderer: self, origins: filterContextOrigins(syntax))
        defer { context.invalidate() }
        return try await filter.resolve(input, arguments, LiquidObject(named), context)
    }

    func prepareFilterExpression(_ source: String, condition: Bool) throws -> LiquidPreparedExpression {
        try budget.step()
        let key = (condition ? "c:" : "v:") + source
        if let cached = preparedFilterExpressions[key] {
            return LiquidPreparedExpression(source: source, isCondition: condition, expression: cached)
        }
        let kind = condition ? "condition" : "expression"
        let wrapped = condition ? "{% if " + source + " %}{% endif %}" : "{{ " + source + " }}"
        let template: LiquidTemplate
        do {
            template = try LiquidTemplate(wrapped, syntaxMode: filterSyntaxMode, extensionProfile: filterProfile,
                                          limits: budget.limits)
        } catch let error as LiquidError {
            if error.code == .syntax { throw LiquidCallbackFailure("invalid \(kind) '\(source)': \(error.message)") }
            throw error
        }
        // The source must stay one expression: anything that closes the
        // wrapping tag early leaves extra nodes and is rejected.
        let expression: LiquidExpression?
        switch template.ast {
        case .template(let nodes) where nodes.count == 1:
            switch nodes[0] {
            case .output(let value, _) where !condition: expression = value
            case .if(let test, let body, let branches, nil, _) where condition && body.isEmpty && branches.isEmpty:
                expression = test
            default: expression = nil
            }
        default: expression = nil
        }
        guard let expression else { throw LiquidCallbackFailure("invalid \(kind) '\(source)': not a single \(kind)") }
        preparedFilterExpressions[key] = expression
        return LiquidPreparedExpression(source: source, isCondition: condition, expression: expression)
    }

    func evaluateForFilterContext(_ expression: LiquidExpression, binding: LiquidObject,
                                  condition: Bool) async throws -> LiquidValue {
        try budget.step()
        if let reads = origins?.reads { noteContextRead(expression, bound: binding.entries.lazy.map(\.key), reads) }
        var incoming = FilterValueBridge(budget: budget, allowSystemValues: systemContextEnabled)
        let value: RuntimeValue
        if binding.entries.isEmpty {
            value = try await evaluateExpression(expression)
        } else {
            var scope = RuntimeVariables()
            scope.reserveCapacity(binding.entries.count)
            var outgoing = FilterValueBridge(budget: budget, allowSystemValues: systemContextEnabled)
            for entry in binding.entries {
                try outgoing.key(entry.key)
                scope[entry.key] = try outgoing.write(entry.value)
            }
            context.pushScope(scope)
            defer { context.popScope() }
            value = try await evaluateExpression(expression)
        }
        try Task.checkCancellation()
        if condition { return .bool(isTruthy(value)) }
        return try incoming.read(value)
    }
}
