// SPDX-License-Identifier: Apache-2.0
//
// Rendering of application tags (ADR 0004, issue #86). Outside
// Sources/Liquid/Rendering on purpose: custom tags run only on the
// asynchronous path (LiquidEngine never takes the synchronous path for a
// profile with tags), so the generated synchronous copy does not need this.

extension Renderer {
    func renderCustomTag(_ tag: CustomTagNode) async throws -> String {
        try Task.checkCancellation()
        try budget.step()
        var incoming = FilterValueBridge(budget: budget, allowSystemValues: systemContextEnabled)
        var positional: [LiquidValue] = []
        for expression in tag.arguments {
            positional.append(try incoming.read(try await evaluateFilterArgumentFast(expression)))
        }
        var named: [LiquidObject.Entry] = []
        for argument in tag.namedArguments {
            try incoming.key(argument.name)
            named.append(.init(argument.name, try incoming.read(try await evaluateFilterArgumentFast(argument.value))))
        }
        var partialName: String?
        if let partial = tag.partial {
            let value = systemPrimary(try await evaluateExpression(partial))
            guard let name = value.stringValue else {
                throw RenderError.tagError(tag.definition.name, underlying: "the partial reference is not a string")
            }
            partialName = name
        } else if let nodes = tag.partialTemplate {
            partBarrier += 1
            defer { partBarrier -= 1 }
            partialName = try await renderNodeListFast(nodes)
        }
        let context = LiquidFilterContext(renderer: self, origins: nil)
        let call = LiquidTagCall(renderer: self, name: tag.definition.name, markup: tag.markup,
                                 arguments: LiquidFilterArguments(positional, named: LiquidObject(named)),
                                 partialName: partialName, body: tag.body, rawBody: tag.rawBody, context: context)
        defer { call.invalidate() }
        try budget.step()
        let output: String
        do {
            output = try await tag.definition.render(call)
        } catch {
            try Task.checkCancellation()
            if let failure = error as? LiquidTagFailure {
                throw RenderError.tagError(tag.definition.name, underlying: failure.message)
            }
            if let failure = error as? LiquidCallbackFailure {
                throw RenderError.tagError(tag.definition.name, underlying: failure.message)
            }
            if error is CancellationError || error is RenderError || error is LoopControlSignal { throw error }
            if reportMode { throw ForeignCallbackFailure(underlying: error) }
            throw error
        }
        try Task.checkCancellation()
        try budget.output(output)
        return output
    }

    func renderCustomTagBody(_ body: [ASTNode]) async throws -> String {
        try budget.step()
        partBarrier += 1
        defer { partBarrier -= 1 }
        return try await renderNodeListFast(body)
    }

    func renderCustomTagPartial(_ name: String, assigning: LiquidObject, scope: LiquidPartialScope) async throws -> String {
        try budget.step()
        var bindings = RuntimeVariables()
        var outgoing = FilterValueBridge(budget: budget, allowSystemValues: systemContextEnabled)
        for entry in assigning.entries {
            try outgoing.key(entry.key)
            bindings[entry.key] = try outgoing.write(entry.value)
        }
        partBarrier += 1
        defer { partBarrier -= 1 }
        return try await renderInclude(template: InlineString(name), with: nil, as: nil, isRender: scope == .isolated,
                                       allowContextFallback: false, presetBindings: bindings)
    }
}
