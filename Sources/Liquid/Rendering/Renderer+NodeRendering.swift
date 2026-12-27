// SPDX-License-Identifier: Apache-2.0
// Adapted from RhoeLiquid; Copyright 2024-2026 Thor Fuchs.
// Modified for Swift-Liquid: internal runtime, standard dialect, invocation-owned state.
//
//  Renderer+NodeRendering.swift
//  LiquidRenderer
//
//

import Foundation

extension Renderer {
    // MARK: - Node Rendering

    internal func renderNode(_ node: ASTNode) async throws -> String {
        if let recorder = origins { return try await renderObservedNode(node, recorder) } // sync:
        return try await renderNodeBody(node)
    }

    internal func renderNodeBody(_ node: ASTNode) async throws -> String {
        try budget.enter()
        defer { budget.activeDepth -= 1 }
        do {
            let output = try await executeNode(node)
            try budget.output(output)
            return output
        } catch let error as RenderError {
            if locateFailures {
                let location: RenderLocation?
                if case .include(_, _, _, _, _, let includeLocation) = node,
               error == .includeDisabled() || error == .illegalIncludeName() {
                    location = includeLocation
                } else {
                    location = node.renderLocation
                }
                recordLocatedFailure(error, location: location)
            }
            guard recoveryEnabled, error.renderErrorCategory != .resource,
                  error.renderErrorCategory != .security else { throw error }
            let location: RenderLocation?
            let diagnosticName: String?
            if case .include(_, _, _, _, _, let includeLocation) = node,
               error == .includeDisabled() || error == .illegalIncludeName() {
                location = includeLocation
                diagnosticName = diagnosticTemplateNameStack.last ?? currentTemplatePath
            } else {
                location = node.renderLocation
                diagnosticName = diagnosticTemplateNameStack.last ?? currentTemplatePath
            }
            origins?.recoveredFailure = true // sync:
            let message = error.message
            diagnostics.append(.init(message: message, line: location?.line, templateName: diagnosticName))
            if reportMode { reportIssues.append(reportIssue(error, location: location, name: diagnosticName, sourceKnown: true)) }
            if location?.suppressErrorText == true {
                switch node {
                case .if, .unless, .for:
                    if RenderingContext.isStaticallyBlankBlock([node]) { return "" }
                default:
                    return ""
                }
            }
            if case .undefinedFilter = error { return "" }
            let prefix = location.map { "Liquid error (\(diagnosticName.map { $0 + " " } ?? "")line \($0.line)): " } ?? "Liquid error: "
            let output = prefix + message
            try budget.output(output)
            return output
        }
    }

    internal func executeNode(_ node: ASTNode) async throws -> String {
        switch node {
        case .template(let nodes):
            return try await renderTemplate(nodes)

        case .text(let content, _):
            return content.string

        case .output(let expression, _):
            if let recorder = origins { return try await renderObservedOutput(expression, node: node, recorder) } // sync:
            return try await renderExpression(expression)

        case .assign(let variable, let value, _):
            return try await renderAssign(variable: variable, value: value)

        case .echo(let expression, _):
            if let recorder = origins { return try await renderObservedOutput(expression, node: node, recorder) } // sync:
            return try await renderExpression(expression)


        case .ifchanged(let nodes):
            partBarrier += 1
            defer { partBarrier -= 1 }
            let output = try await renderTemplate(nodes)
            if output == lastIfChanged { return "" }
            lastIfChanged = output
            return output
        case .customTag(let tag):
            if tag.definition.builtin != nil { return try await renderLayoutTag(tag) }
            return try await renderCustomTag(tag) // sync: return try synchronousPathReachedSuspension(tag)
        case .comment:
            return ""

        case .if(let condition, let thenNodes, let elsifBranches, let elseNodes, _):
            return try await renderIf(condition: condition, then: thenNodes, elsif: elsifBranches, else: elseNodes)

        case .unless(let condition, let thenNodes, let elseNodes, _):
            return try await renderUnless(condition: condition, then: thenNodes, else: elseNodes)

        case .case(let value, let branches, _):
            return try await renderCase(value: value, branches: branches)

        case .for(let variable, let collection, let body, let empty, let params):
            return try await renderFor(variable: variable, collection: collection, body: body, empty: empty, params: params)

        case .tablerow(let variable, let collection, let body, let params):
            return try await renderTableRow(variable: variable, collection: collection, body: body, params: params)

        case .capture(let variable, let body, _):
            return try await renderCapture(variable: variable, body: body)

        case .increment(let name, _):
            return try await renderIncrement(name: name)

        case .decrement(let name, _):
            return try await renderDecrement(name: name)

        case .break:
            throw LoopControlSignal.breakLoop

        case .continue:
            throw LoopControlSignal.continueLoop

        case .cycle(let group, let items, let site):
            return try await renderCycle(group: group, items: items, site: site)

        case .raw(let content, _):
            return content.string

        case .liquid(let nodes):
            return try await renderTemplate(nodes)

        case .include(let template, let reference, let withVars, let asVar, let isRender, _):
            if isolatedRenderDepth > 0, !isRender {
                throw RenderError.includeDisabled()
            }
            let shopifyNames: Bool
            switch templateLoader {
            case .legacy, .sources: shopifyNames = true
            case .exact, nil: shopifyNames = false
            }
            if !isRender && shopifyNames {
                if case .literal(.string) = reference {
                    return try await renderInclude(template: template, with: withVars, as: asVar, isRender: false, allowContextFallback: false)
                }
                let value = systemPrimary(try await evaluateExpression(reference))
                guard let name = value.stringValue else { throw RenderError.illegalIncludeName() }
                return try await renderInclude(template: InlineString(name), with: withVars, as: asVar, isRender: false, allowContextFallback: false)
            }
            if case .access = reference {
                let value = try await evaluateExpression(reference)
                guard let name = systemPrimary(value).stringValue else { throw RenderError.illegalIncludeName() }
                return try await renderInclude(template: InlineString(name), with: withVars, as: asVar, isRender: isRender, allowContextFallback: false)
            }
            if case .literal(.string) = reference {} else if case .variable = reference {} else {
                throw RenderError.illegalIncludeName()
            }
            return try await renderInclude(template: template, with: withVars, as: asVar, isRender: isRender)

        }
    }

    internal func renderTemplate(_ nodes: [ASTNode], staticCapacityHint: Int? = nil) async throws -> String {
        // Only the root template's own node list writes to a sink.
        let rootSink = sinkWriter.flatMap { $0.rootArmed ? $0 : nil } // sync:
        rootSink?.rootArmed = false // sync:
        switch nodes.count {
        case 0:
            return ""
        case 1:
            return try await renderNode(nodes[0])
        default:
            break
        }

        var output = String()
        let staticCapacity = staticCapacityHint ?? estimatedStaticCapacity(for: nodes)
        if staticCapacity > 0 {
            output.reserveCapacity(staticCapacity)
        }

        for node in nodes {
            try budget.checkpoint()
            do {
                let piece = try await renderNode(node)
                output.append(piece)
                try await rootSink?.write(piece) // sync:
            }
            catch let signal as LoopControlSignal {
                output.append(signal.partialOutput)
                // The root renderer or an isolated render boundary consumes
                // this signal; intermediate blocks must preserve it.
                throw signal.carrying(output)
            }
        }

        return output
    }

    internal func renderSimpleNodeListFast(_ nodes: [ASTNode], staticCapacityHint: Int) async throws -> String {
        if recoveryEnabled || observing { return try await renderTemplate(nodes, staticCapacityHint: staticCapacityHint) }


        switch nodes.count {
        case 0:
            return ""
        case 1:
            switch nodes[0] {
            case .text(let content, _), .raw(let content, _):
                return content.string
            case .output(let expression, let location), .echo(let expression, let location):
                do { return try await renderExpressionFast(expression) }
                catch let error as RenderError { recordLocatedFailure(error, location: location); throw error }
            default:
                return try await renderNode(nodes[0])
            }
        case 2:
            var output = String()
            if staticCapacityHint > 0 {
                output.reserveCapacity(staticCapacityHint)
            }
            do { try await appendRenderedSimpleNodePairFast(nodes[0], nodes[1], to: &output) }
            catch let signal as LoopControlSignal { throw signal.carrying(output + signal.partialOutput) }
            return output
        case 3:
            var output = String()
            if staticCapacityHint > 0 {
                output.reserveCapacity(staticCapacityHint)
            }
            do { try await appendRenderedSimpleNodeTripleFast(nodes[0], nodes[1], nodes[2], to: &output) }
            catch let signal as LoopControlSignal { throw signal.carrying(output + signal.partialOutput) }
            return output
        default:
            break
        }

        var output = String()
        if staticCapacityHint > 0 {
            output.reserveCapacity(staticCapacityHint)
        }

        do { try await appendRenderedSimpleNodeListFast(nodes, to: &output) }
        catch let signal as LoopControlSignal { throw signal.carrying(output + signal.partialOutput) }
        return output
    }

    internal func appendRenderedSimpleNodeListFast(_ nodes: [ASTNode], to output: inout String) async throws {
        if recoveryEnabled || observing { output.append(try await renderTemplate(nodes)); return }


        switch nodes.count {
        case 0:
            return
        case 1:
            try await appendRenderedSimpleNodeFast(nodes[0], to: &output)
            return
        case 2:
            try await appendRenderedSimpleNodePairFast(nodes[0], nodes[1], to: &output)
            return
        case 3:
            try await appendRenderedSimpleNodeTripleFast(nodes[0], nodes[1], nodes[2], to: &output)
            return
        default:
            break
        }

        for node in nodes {
            try budget.checkpoint()
            try await appendRenderedSimpleNodeFast(node, to: &output)
        }
    }

    @inline(__always)
    internal func appendRenderedSimpleNodeFast(_ node: ASTNode, to output: inout String) async throws {
        if recoveryEnabled || observing { output.append(try await renderNode(node)); return }
        switch node {
        case .text(let content, _), .raw(let content, _):
            output.append(content.string)
        case .output(let expression, let location), .echo(let expression, let location):
            try await appendLocatedExpressionFast(expression, location: location, to: &output)
        default:
            output.append(try await renderNode(node))
        }
    }

    @inline(__always)
    internal func appendRenderedSimpleNodePairFast(
        _ first: ASTNode,
        _ second: ASTNode,
        to output: inout String
    ) async throws {
        if locateFailures {
            try await appendRenderedSimpleNodeFast(first, to: &output)
            try await appendRenderedSimpleNodeFast(second, to: &output)
            return
        }
        switch (first, second) {
        case (.text(let leading, _), .text(let trailing, _)),
             (.text(let leading, _), .raw(let trailing, _)),
             (.raw(let leading, _), .text(let trailing, _)),
             (.raw(let leading, _), .raw(let trailing, _)):
            output.append(leading.string)
            output.append(trailing.string)
            return

        case (.text(let leading, _), .output(let expression, _)),
             (.text(let leading, _), .echo(let expression, _)),
             (.raw(let leading, _), .output(let expression, _)),
             (.raw(let leading, _), .echo(let expression, _)):
            output.append(leading.string)
            try await appendRenderedExpressionFast(expression, to: &output)
            return

        case (.output(let expression, _), .text(let trailing, _)),
             (.output(let expression, _), .raw(let trailing, _)),
             (.echo(let expression, _), .text(let trailing, _)),
             (.echo(let expression, _), .raw(let trailing, _)):
            try await appendRenderedExpressionFast(expression, to: &output)
            output.append(trailing.string)
            return

        default:
            break
        }

        try await appendRenderedSimpleNodeFast(first, to: &output)
        try await appendRenderedSimpleNodeFast(second, to: &output)
    }

    @inline(__always)
    internal func appendRenderedSimpleNodeTripleFast(
        _ first: ASTNode,
        _ second: ASTNode,
        _ third: ASTNode,
        to output: inout String
    ) async throws {
        if locateFailures {
            try await appendRenderedSimpleNodeFast(first, to: &output)
            try await appendRenderedSimpleNodeFast(second, to: &output)
            try await appendRenderedSimpleNodeFast(third, to: &output)
            return
        }
        switch (first, second, third) {
        case (.text(let leading, _), .output(let expression, _), .text(let trailing, _)),
             (.text(let leading, _), .output(let expression, _), .raw(let trailing, _)),
             (.text(let leading, _), .echo(let expression, _), .text(let trailing, _)),
             (.text(let leading, _), .echo(let expression, _), .raw(let trailing, _)),
             (.raw(let leading, _), .output(let expression, _), .text(let trailing, _)),
             (.raw(let leading, _), .output(let expression, _), .raw(let trailing, _)),
             (.raw(let leading, _), .echo(let expression, _), .text(let trailing, _)),
             (.raw(let leading, _), .echo(let expression, _), .raw(let trailing, _)):
            output.append(leading.string)
            try await appendRenderedExpressionFast(expression, to: &output)
            output.append(trailing.string)
            return

        default:
            break
        }

        try await appendRenderedSimpleNodeFast(first, to: &output)
        try await appendRenderedSimpleNodeFast(second, to: &output)
        try await appendRenderedSimpleNodeFast(third, to: &output)
    }

    @inline(__always)
    internal func appendLoopBodyRenderPlanFast(
        _ plan: LoopBodyRenderPlan,
        locations: [RenderLocation?]? = nil,
        to output: inout String
    ) async throws {
        switch plan {
        case .single(let prefix, let expression, let suffix):
            output.append(prefix.string)
            try await appendLocatedExpressionFast(expression, location: locations?.first ?? nil, to: &output)
            output.append(suffix.string)

        case .double(let prefix, let first, let middle, let second, let suffix):
            output.append(prefix.string)
            try await appendLocatedExpressionFast(first, location: locations?.first ?? nil, to: &output)
            output.append(middle.string)
            try await appendLocatedExpressionFast(second, location: (locations?.count ?? 0) > 1 ? locations?[1] : nil, to: &output)
            output.append(suffix.string)
        }
    }

    internal func recordLocatedFailure(_ error: RenderError, location: RenderLocation?) {
        guard locateFailures, !observedFailure, error.renderErrorCategory != .resource,
              error.renderErrorCategory != .security else { return }
        observedFailure = true
        let name = diagnosticTemplateNameStack.last ?? currentTemplatePath
        firstFailure = .init(message: error.message, line: location?.hasOriginalSource == true ? location?.line : nil,
                             templateName: name)
        if reportMode { firstReportIssue = reportIssue(error, location: location, name: name, sourceKnown: true) }
    }

    internal func reportIssue(_ error: RenderError, location: RenderLocation?, name: String?, sourceKnown: Bool = false) -> LiquidIssue {
        let code: LiquidDiagnosticCode
        switch error {
        case .reportHostFilter, .reportHostFailure: code = .recoverableHost
        default: code = .runtime
        }
        var reportName = name
        if let path = currentTemplatePath {
            // Legacy lookup uses Swift String equality. Preserve the actual
            // stored key's bytes without changing legacy diagnostic text.
            switch templateLoader {
            case .sources(let sources):
                if let index = sources.sources.index(forKey: path) { reportName = sources.sources[index].key }
            case .legacy(let templates):
                if let index = templates.templates.index(forKey: path) { reportName = templates.templates[index].key }
            default: break
            }
        }
        let source: LiquidSourceLocation?
        if let location, location.hasOriginalSource {
            source = .init(sourceID: reportName.map { .partial($0) } ?? .root,
                           extent: .unavailable, line: location.line, column: nil)
        } else if sourceKnown {
            source = .init(sourceID: reportName.map { .partial($0) } ?? .root,
                           extent: .unavailable, line: nil, column: nil)
        } else { source = nil }
        return .init(code: code, phase: .rendering, message: error.message, source: source, resource: nil)
    }

    internal func outputLocations(in nodes: [ASTNode]) -> [RenderLocation?] {
        var result: [RenderLocation?] = []
        for node in nodes {
            switch node {
            case .output(_, let location), .echo(_, let location): result.append(location)
            default: break
            }
        }
        return result
    }

    @inline(__always)
    internal func appendLocatedExpressionFast(_ expression: LiquidExpression, location: RenderLocation?, to output: inout String) async throws {
        guard locateFailures else { try await appendRenderedExpressionFast(expression, to: &output); return }
        do { try await appendRenderedExpressionFast(expression, to: &output) }
        catch let error as RenderError { recordLocatedFailure(error, location: location); throw error }
    }

    @inline(__always)
    internal func appendRenderedExpressionFast(
        _ expression: LiquidExpression,
        to output: inout String
    ) async throws {
        guard !autoEscapeEnabled else {
            output.append(try await renderExpressionFast(expression))
            return
        }

        switch expression {
        case .literal(let value):
            try appendStringifiedUnescapedValueFast(try evaluateValue(value), to: &output)

        case .variable(let name):
            try appendStringifiedUnescapedValueFast(ordinaryHostValue(context.getVariable(name.string) ?? .null), to: &output)

        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                try appendStringifiedUnescapedValueFast(value ?? .null, to: &output)
            } else if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                try appendStringifiedUnescapedValueFast(context.getVariable(path) ?? .null, to: &output)
            } else {
                output.append(try await renderExpressionFast(expression))
            }

        case .filtered:
            output.append(try await renderExpressionFast(expression))

        default:
            output.append(try await renderExpressionFast(expression))
        }
    }

    @inline(__always)
    internal func appendStringifiedUnescapedValueFast(_ value: RuntimeValue, to output: inout String) throws {
        let value = systemPrimary(value)
        switch value {
        case .string(let str):
            output.append(str)
        case .safeHTML(let safeHTML):
            output.append(safeHTML.value)
        case .number(let num):
            output.append(formatDouble(num))
        case .integer(let num):
            output.append(String(num))
        case .bool(let bool):
            output.append(bool ? "true" : "false")
        case .null:
            return
        case .array, .object, .record:
            output.append(try renderStringify(value))
        default:
            output.append(String(describing: value.legacyBoxed))
        }
    }

    @inline(__always)
    internal func renderNodeListFast(_ nodes: [ASTNode], staticCapacityHint: Int? = nil) async throws -> String {
        let staticCapacity = staticCapacityHint ?? estimatedStaticCapacity(for: nodes)
        return try await renderSimpleNodeListFast(nodes, staticCapacityHint: staticCapacity)
    }

    @inline(__always)
    internal func estimatedStaticCapacity(for nodes: [ASTNode]) -> Int {
        var total = 0
        for node in nodes {
            switch node {
            case .text(let content, _), .raw(let content, _):
                total += content.utf8Count
            default:
                continue
            }
        }
        return total
    }

    internal func bodyNeedsImplicitLoopObject(named variableName: String, nodes: [ASTNode]) -> Bool {
        nodesReferenceVariable(named: variableName, nodes)
    }

    internal func expressionReferencesVariable(_ expression: LiquidExpression, named variableName: String) -> Bool {
        Liquid.expressionReferencesVariable(expression, named: variableName)
    }

    internal func expressionToPath(_ expression: LiquidExpression) -> String {
        switch expression {
        case .variable(let name):
            return name.string
        case .access(let base, let key, _):
            let basePath = expressionToPath(base)
            switch key {
            case .literal(.string(let keyName)):
                return basePath.isEmpty ? keyName.string : "\(basePath).\(keyName.string)"
            case .literal(.number(let num, _)):
                return "\(basePath)[\(integerValue(double: num).map(String.init) ?? String(num))]"
            default:
                return basePath
            }
        case .range(let start, let end):
            let startStr = expressionToPathForRange(start)
            let endStr = expressionToPathForRange(end)
            return "(\(startStr)..\(endStr))"
        case .literal(.integer(let number)): return String(number)
        case .literal(.number(let num, _)):
            return integerValue(double: num).map(String.init) ?? String(num)
        case .literal(.string(let s)):
            return s.string
        default:
            return String(describing: expression)
        }
    }

    internal func expressionToPathForRange(_ expression: LiquidExpression) -> String {
        if case .literal(.number(let num, _)) = expression {
            return integerValue(double: num).map(String.init) ?? String(num)
        }
        return expressionToPath(expression)
    }

    @inline(__always)


    internal func prepareASTForRendering(_ node: ASTNode) async throws -> ASTNode {
        return node
    }

    internal var currentTemplatePath: String? {
        templatePathStack.last
    }

    internal func resetTemplatePathStack() {
        diagnosticTemplateNameStack.removeAll(keepingCapacity: true)
        if !templatePathStack.isEmpty {
            templatePathStack.removeAll(keepingCapacity: true)
        }

        if let rootTemplatePath {
            templatePathStack.append(rootTemplatePath)
        }
    }



    internal func mapTemplateLoaderError(_ error: TemplateLoaderError, template: String) -> RenderError {
        switch error {
        case .templateNotFound(let path):
            return .templateNotFound(path)
        case .hostMissing(let message):
            return .custom(message)
        case .pathTraversal(let detail), .absolutePathNotAllowed(let detail):
            return .accessDenied(detail)
        case .invalidPath(let detail), .invalidExtension(let detail), .ioError(let detail):
            return .includeError(template, reason: detail)
        }
    }

    internal func withAuthoringScope<T>(
        for node: ASTNode,
        templatePath: String?,
        operation: () async throws -> T
    ) async throws -> T {
        return try await operation()
    }











    internal func renderAssign(variable: InlineString, value: LiquidExpression) async throws -> String {
        if let recorder = origins { return try await renderObservedAssign(variable: variable, value: value, recorder) } // sync:
        let evaluatedValue = try await evaluateExpression(value)
        // Shopify Liquid: assign always sets at root scope so variables persist after loops/blocks
        context.setRootVariable(variable.string, value: evaluatedValue)
        return "" // Assign produces no output
    }
}

// MARK: - Generated synchronous variants
// Generated by Scripts/generate_sync_renderer.py from the async functions
// above. Do not edit by hand: change the async original and rerun the script.

extension Renderer {
    internal func renderNode(_ node: ASTNode) throws -> String {
        return try renderNodeBody(node)
    }

    internal func renderNodeBody(_ node: ASTNode) throws -> String {
        try budget.enter()
        defer { budget.activeDepth -= 1 }
        do {
            let output = try executeNode(node)
            try budget.output(output)
            return output
        } catch let error as RenderError {
            if locateFailures {
                let location: RenderLocation?
                if case .include(_, _, _, _, _, let includeLocation) = node,
               error == .includeDisabled() || error == .illegalIncludeName() {
                    location = includeLocation
                } else {
                    location = node.renderLocation
                }
                recordLocatedFailure(error, location: location)
            }
            guard recoveryEnabled, error.renderErrorCategory != .resource,
                  error.renderErrorCategory != .security else { throw error }
            let location: RenderLocation?
            let diagnosticName: String?
            if case .include(_, _, _, _, _, let includeLocation) = node,
               error == .includeDisabled() || error == .illegalIncludeName() {
                location = includeLocation
                diagnosticName = diagnosticTemplateNameStack.last ?? currentTemplatePath
            } else {
                location = node.renderLocation
                diagnosticName = diagnosticTemplateNameStack.last ?? currentTemplatePath
            }
            let message = error.message
            diagnostics.append(.init(message: message, line: location?.line, templateName: diagnosticName))
            if reportMode { reportIssues.append(reportIssue(error, location: location, name: diagnosticName, sourceKnown: true)) }
            if location?.suppressErrorText == true {
                switch node {
                case .if, .unless, .for:
                    if RenderingContext.isStaticallyBlankBlock([node]) { return "" }
                default:
                    return ""
                }
            }
            if case .undefinedFilter = error { return "" }
            let prefix = location.map { "Liquid error (\(diagnosticName.map { $0 + " " } ?? "")line \($0.line)): " } ?? "Liquid error: "
            let output = prefix + message
            try budget.output(output)
            return output
        }
    }

    internal func executeNode(_ node: ASTNode) throws -> String {
        switch node {
        case .template(let nodes):
            return try renderTemplate(nodes)

        case .text(let content, _):
            return content.string

        case .output(let expression, _):
            return try renderExpression(expression)

        case .assign(let variable, let value, _):
            return try renderAssign(variable: variable, value: value)

        case .echo(let expression, _):
            return try renderExpression(expression)


        case .ifchanged(let nodes):
            partBarrier += 1
            defer { partBarrier -= 1 }
            let output = try renderTemplate(nodes)
            if output == lastIfChanged { return "" }
            lastIfChanged = output
            return output
        case .customTag(let tag):
            if tag.definition.builtin != nil { return try renderLayoutTag(tag) }
            return try synchronousPathReachedSuspension(tag)
        case .comment:
            return ""

        case .if(let condition, let thenNodes, let elsifBranches, let elseNodes, _):
            return try renderIf(condition: condition, then: thenNodes, elsif: elsifBranches, else: elseNodes)

        case .unless(let condition, let thenNodes, let elseNodes, _):
            return try renderUnless(condition: condition, then: thenNodes, else: elseNodes)

        case .case(let value, let branches, _):
            return try renderCase(value: value, branches: branches)

        case .for(let variable, let collection, let body, let empty, let params):
            return try renderFor(variable: variable, collection: collection, body: body, empty: empty, params: params)

        case .tablerow(let variable, let collection, let body, let params):
            return try renderTableRow(variable: variable, collection: collection, body: body, params: params)

        case .capture(let variable, let body, _):
            return try renderCapture(variable: variable, body: body)

        case .increment(let name, _):
            return try renderIncrement(name: name)

        case .decrement(let name, _):
            return try renderDecrement(name: name)

        case .break:
            throw LoopControlSignal.breakLoop

        case .continue:
            throw LoopControlSignal.continueLoop

        case .cycle(let group, let items, let site):
            return try renderCycle(group: group, items: items, site: site)

        case .raw(let content, _):
            return content.string

        case .liquid(let nodes):
            return try renderTemplate(nodes)

        case .include(let template, let reference, let withVars, let asVar, let isRender, _):
            if isolatedRenderDepth > 0, !isRender {
                throw RenderError.includeDisabled()
            }
            let shopifyNames: Bool
            switch templateLoader {
            case .legacy, .sources: shopifyNames = true
            case .exact, nil: shopifyNames = false
            }
            if !isRender && shopifyNames {
                if case .literal(.string) = reference {
                    return try renderInclude(template: template, with: withVars, as: asVar, isRender: false, allowContextFallback: false)
                }
                let value = systemPrimary(try evaluateExpression(reference))
                guard let name = value.stringValue else { throw RenderError.illegalIncludeName() }
                return try renderInclude(template: InlineString(name), with: withVars, as: asVar, isRender: false, allowContextFallback: false)
            }
            if case .access = reference {
                let value = try evaluateExpression(reference)
                guard let name = systemPrimary(value).stringValue else { throw RenderError.illegalIncludeName() }
                return try renderInclude(template: InlineString(name), with: withVars, as: asVar, isRender: isRender, allowContextFallback: false)
            }
            if case .literal(.string) = reference {} else if case .variable = reference {} else {
                throw RenderError.illegalIncludeName()
            }
            return try renderInclude(template: template, with: withVars, as: asVar, isRender: isRender)

        }
    }

    internal func renderTemplate(_ nodes: [ASTNode], staticCapacityHint: Int? = nil) throws -> String {
        // Only the root template's own node list writes to a sink.
        switch nodes.count {
        case 0:
            return ""
        case 1:
            return try renderNode(nodes[0])
        default:
            break
        }

        var output = String()
        let staticCapacity = staticCapacityHint ?? estimatedStaticCapacity(for: nodes)
        if staticCapacity > 0 {
            output.reserveCapacity(staticCapacity)
        }

        for node in nodes {
            try budget.checkpoint()
            do {
                let piece = try renderNode(node)
                output.append(piece)
            }
            catch let signal as LoopControlSignal {
                output.append(signal.partialOutput)
                // The root renderer or an isolated render boundary consumes
                // this signal; intermediate blocks must preserve it.
                throw signal.carrying(output)
            }
        }

        return output
    }

    internal func renderSimpleNodeListFast(_ nodes: [ASTNode], staticCapacityHint: Int) throws -> String {
        if recoveryEnabled || observing { return try renderTemplate(nodes, staticCapacityHint: staticCapacityHint) }


        switch nodes.count {
        case 0:
            return ""
        case 1:
            switch nodes[0] {
            case .text(let content, _), .raw(let content, _):
                return content.string
            case .output(let expression, let location), .echo(let expression, let location):
                do { return try renderExpressionFast(expression) }
                catch let error as RenderError { recordLocatedFailure(error, location: location); throw error }
            default:
                return try renderNode(nodes[0])
            }
        case 2:
            var output = String()
            if staticCapacityHint > 0 {
                output.reserveCapacity(staticCapacityHint)
            }
            do { try appendRenderedSimpleNodePairFast(nodes[0], nodes[1], to: &output) }
            catch let signal as LoopControlSignal { throw signal.carrying(output + signal.partialOutput) }
            return output
        case 3:
            var output = String()
            if staticCapacityHint > 0 {
                output.reserveCapacity(staticCapacityHint)
            }
            do { try appendRenderedSimpleNodeTripleFast(nodes[0], nodes[1], nodes[2], to: &output) }
            catch let signal as LoopControlSignal { throw signal.carrying(output + signal.partialOutput) }
            return output
        default:
            break
        }

        var output = String()
        if staticCapacityHint > 0 {
            output.reserveCapacity(staticCapacityHint)
        }

        do { try appendRenderedSimpleNodeListFast(nodes, to: &output) }
        catch let signal as LoopControlSignal { throw signal.carrying(output + signal.partialOutput) }
        return output
    }

    internal func appendRenderedSimpleNodeListFast(_ nodes: [ASTNode], to output: inout String) throws {
        if recoveryEnabled || observing { output.append(try renderTemplate(nodes)); return }


        switch nodes.count {
        case 0:
            return
        case 1:
            try appendRenderedSimpleNodeFast(nodes[0], to: &output)
            return
        case 2:
            try appendRenderedSimpleNodePairFast(nodes[0], nodes[1], to: &output)
            return
        case 3:
            try appendRenderedSimpleNodeTripleFast(nodes[0], nodes[1], nodes[2], to: &output)
            return
        default:
            break
        }

        for node in nodes {
            try budget.checkpoint()
            try appendRenderedSimpleNodeFast(node, to: &output)
        }
    }

    @inline(__always)
    internal func appendRenderedSimpleNodeFast(_ node: ASTNode, to output: inout String) throws {
        if recoveryEnabled || observing { output.append(try renderNode(node)); return }
        switch node {
        case .text(let content, _), .raw(let content, _):
            output.append(content.string)
        case .output(let expression, let location), .echo(let expression, let location):
            try appendLocatedExpressionFast(expression, location: location, to: &output)
        default:
            output.append(try renderNode(node))
        }
    }

    @inline(__always)
    internal func appendRenderedSimpleNodePairFast(
        _ first: ASTNode,
        _ second: ASTNode,
        to output: inout String
    ) throws {
        if locateFailures {
            try appendRenderedSimpleNodeFast(first, to: &output)
            try appendRenderedSimpleNodeFast(second, to: &output)
            return
        }
        switch (first, second) {
        case (.text(let leading, _), .text(let trailing, _)),
             (.text(let leading, _), .raw(let trailing, _)),
             (.raw(let leading, _), .text(let trailing, _)),
             (.raw(let leading, _), .raw(let trailing, _)):
            output.append(leading.string)
            output.append(trailing.string)
            return

        case (.text(let leading, _), .output(let expression, _)),
             (.text(let leading, _), .echo(let expression, _)),
             (.raw(let leading, _), .output(let expression, _)),
             (.raw(let leading, _), .echo(let expression, _)):
            output.append(leading.string)
            try appendRenderedExpressionFast(expression, to: &output)
            return

        case (.output(let expression, _), .text(let trailing, _)),
             (.output(let expression, _), .raw(let trailing, _)),
             (.echo(let expression, _), .text(let trailing, _)),
             (.echo(let expression, _), .raw(let trailing, _)):
            try appendRenderedExpressionFast(expression, to: &output)
            output.append(trailing.string)
            return

        default:
            break
        }

        try appendRenderedSimpleNodeFast(first, to: &output)
        try appendRenderedSimpleNodeFast(second, to: &output)
    }

    @inline(__always)
    internal func appendRenderedSimpleNodeTripleFast(
        _ first: ASTNode,
        _ second: ASTNode,
        _ third: ASTNode,
        to output: inout String
    ) throws {
        if locateFailures {
            try appendRenderedSimpleNodeFast(first, to: &output)
            try appendRenderedSimpleNodeFast(second, to: &output)
            try appendRenderedSimpleNodeFast(third, to: &output)
            return
        }
        switch (first, second, third) {
        case (.text(let leading, _), .output(let expression, _), .text(let trailing, _)),
             (.text(let leading, _), .output(let expression, _), .raw(let trailing, _)),
             (.text(let leading, _), .echo(let expression, _), .text(let trailing, _)),
             (.text(let leading, _), .echo(let expression, _), .raw(let trailing, _)),
             (.raw(let leading, _), .output(let expression, _), .text(let trailing, _)),
             (.raw(let leading, _), .output(let expression, _), .raw(let trailing, _)),
             (.raw(let leading, _), .echo(let expression, _), .text(let trailing, _)),
             (.raw(let leading, _), .echo(let expression, _), .raw(let trailing, _)):
            output.append(leading.string)
            try appendRenderedExpressionFast(expression, to: &output)
            output.append(trailing.string)
            return

        default:
            break
        }

        try appendRenderedSimpleNodeFast(first, to: &output)
        try appendRenderedSimpleNodeFast(second, to: &output)
        try appendRenderedSimpleNodeFast(third, to: &output)
    }

    @inline(__always)
    internal func appendLoopBodyRenderPlanFast(
        _ plan: LoopBodyRenderPlan,
        locations: [RenderLocation?]? = nil,
        to output: inout String
    ) throws {
        switch plan {
        case .single(let prefix, let expression, let suffix):
            output.append(prefix.string)
            try appendLocatedExpressionFast(expression, location: locations?.first ?? nil, to: &output)
            output.append(suffix.string)

        case .double(let prefix, let first, let middle, let second, let suffix):
            output.append(prefix.string)
            try appendLocatedExpressionFast(first, location: locations?.first ?? nil, to: &output)
            output.append(middle.string)
            try appendLocatedExpressionFast(second, location: (locations?.count ?? 0) > 1 ? locations?[1] : nil, to: &output)
            output.append(suffix.string)
        }
    }

    @inline(__always)
    internal func appendLocatedExpressionFast(_ expression: LiquidExpression, location: RenderLocation?, to output: inout String) throws {
        guard locateFailures else { try appendRenderedExpressionFast(expression, to: &output); return }
        do { try appendRenderedExpressionFast(expression, to: &output) }
        catch let error as RenderError { recordLocatedFailure(error, location: location); throw error }
    }

    @inline(__always)
    internal func appendRenderedExpressionFast(
        _ expression: LiquidExpression,
        to output: inout String
    ) throws {
        guard !autoEscapeEnabled else {
            output.append(try renderExpressionFast(expression))
            return
        }

        switch expression {
        case .literal(let value):
            try appendStringifiedUnescapedValueFast(try evaluateValue(value), to: &output)

        case .variable(let name):
            try appendStringifiedUnescapedValueFast(ordinaryHostValue(context.getVariable(name.string) ?? .null), to: &output)

        case .access:
            if !systemContextEnabled, !hostContextEnabled, let value = context.getStaticPathVariable(expression) {
                try appendStringifiedUnescapedValueFast(value ?? .null, to: &output)
            } else if !systemContextEnabled, let path = expression.staticVariablePath,
               (!hostContextEnabled || canUseStaticPath(path)) {
                try appendStringifiedUnescapedValueFast(context.getVariable(path) ?? .null, to: &output)
            } else {
                output.append(try renderExpressionFast(expression))
            }

        case .filtered:
            output.append(try renderExpressionFast(expression))

        default:
            output.append(try renderExpressionFast(expression))
        }
    }

    @inline(__always)
    internal func renderNodeListFast(_ nodes: [ASTNode], staticCapacityHint: Int? = nil) throws -> String {
        let staticCapacity = staticCapacityHint ?? estimatedStaticCapacity(for: nodes)
        return try renderSimpleNodeListFast(nodes, staticCapacityHint: staticCapacity)
    }

    internal func prepareASTForRendering(_ node: ASTNode) throws -> ASTNode {
        return node
    }

    internal func withAuthoringScope<T>(
        for node: ASTNode,
        templatePath: String?,
        operation: () throws -> T
    ) throws -> T {
        return try operation()
    }

    internal func renderAssign(variable: InlineString, value: LiquidExpression) throws -> String {
        let evaluatedValue = try evaluateExpression(value)
        // Shopify Liquid: assign always sets at root scope so variables persist after loops/blocks
        context.setRootVariable(variable.string, value: evaluatedValue)
        return "" // Assign produces no output
    }
}
