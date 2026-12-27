// SPDX-License-Identifier: Apache-2.0
//
// Rendering of the `layouts` profile (issue #102, ADR 0005). Written once as
// async code; Scripts/generate_sync_renderer.py adds the synchronous copies.

/// Where a fill was written: its template stack, block frames and, for slot
/// content, the caller's variable scope.
internal struct LayoutFillOrigin {
    let templatePaths: [String]
    let diagnosticNames: [String]
    let frames: [LayoutFrame]
    let scope: LayoutCallerScope?
    /// Output-origin call sites (`includeStack`) where the fill was written.
    let callSites: [LiquidSourceRange]
}

/// The caller's scope, restored while slot content renders.
internal struct LayoutCallerScope {
    let state: RenderingContext.SavedState
    let liquidBaseScopeDepth: Int
    let liquidLocalScopeDepth: Int
    let isolatedRenderDepth: Int
}

/// Content that replaces a block: nodes of the template that wrote it, or the
/// already rendered default-slot content.
internal struct LayoutFill {
    enum Content {
        case nodes([ASTNode])
        /// Rendered default-slot content and the parts and output origins recorded
        /// while it rendered.
        case rendered(String, parts: [PartRecorder.Entry], origins: [OriginRecorder.Entry])
    }
    let content: Content
    let origin: LayoutFillOrigin?
}

/// The fills for the blocks of one layout or embedded partial. `depth` is the
/// template stack depth of that template; blocks of other templates (such as its
/// includes) keep their own content.
internal struct LayoutFrame {
    let depth: Int
    let fills: [String: [LayoutFill]]
}

extension Renderer {
    func renderLayoutTag(_ tag: CustomTagNode) async throws -> String {
        try Task.checkCancellation()
        try budget.step()
        switch tag.definition.builtin {
        case .layout?: return try await renderLayout(tag)
        case .embed?: return try await renderEmbed(tag)
        case .part?: return try await renderPart(tag)
        case .block?, nil: return try await renderBlock(tag)
        }
    }

    /// `{% part %}`: renders the body in place. A report that records parts also
    /// lists the part (LiquidParts.swift, async path only).
    private func renderPart(_ tag: CustomTagNode) async throws -> String {
        guard partBarrier == 0 else {
            throw RenderError.tagError("part", underlying:
                "a part cannot render inside capture, ifchanged, an application tag or block.super content")
        }
        if let recorder = partRecorder { return try await renderRecordedPart(tag, recorder) } // sync:
        return try await renderNodeListFast(tag.body ?? [])
    }

    private func layoutTemplateName(_ tag: CustomTagNode) async throws -> String {
        guard let partial = tag.partial else {
            throw RenderError.tagError(tag.definition.name, underlying: "the template name is missing")
        }
        let value = systemPrimary(try await evaluateExpression(partial))
        guard let name = value.stringValue else {
            throw RenderError.tagError(tag.definition.name, underlying: "the template name is not a string")
        }
        return name
    }

    private func layoutBindings(_ tag: CustomTagNode) async throws -> RuntimeVariables {
        var bindings = RuntimeVariables()
        for argument in tag.namedArguments {
            bindings[argument.name] = try await evaluateExpression(argument.value)
        }
        return bindings
    }

    private func currentFillOrigin(scope: LayoutCallerScope?) -> LayoutFillOrigin {
        LayoutFillOrigin(templatePaths: templatePathStack, diagnosticNames: diagnosticTemplateNameStack,
                         frames: layoutFrames, scope: scope, callSites: origins?.callSites ?? [])
    }

    /// The frame that applies to blocks of the template rendering now.
    private var activeLayoutFrame: LayoutFrame? {
        guard let frame = layoutFrames.last, frame.depth == templatePathStack.count else { return nil }
        return frame
    }

    /// `{% layout %}`: the page's named blocks become fills, everything else renders
    /// now (its assigns stay visible) and fills the anonymous block. The layout
    /// renders in the page's scope, like `include`, with the arguments on top.
    private func renderLayout(_ tag: CustomTagNode) async throws -> String {
        let name = try await layoutTemplateName(tag)
        let bindings = try await layoutBindings(tag)
        let origin = currentFillOrigin(scope: nil)
        var fills: [String: [LayoutFill]] = [:]
        var loose = ""
        let partMark = partRecorder?.mark // sync:
        let originMark = origins?.mark // sync:
        for node in tag.body ?? [] {
            if case .customTag(let block) = node, block.definition.builtin == .block, !block.markup.isEmpty {
                fills[block.markup] = [LayoutFill(content: .nodes(block.body ?? []), origin: origin)]
                continue
            }
            loose += try await renderNode(node)
            try budget.output(loose)
        }
        let looseParts = partRecorder?.detach(from: partMark) ?? [] // sync: let looseParts: [PartRecorder.Entry] = []
        let looseOrigins = origins?.detach(from: originMark) ?? [] // sync: let looseOrigins: [OriginRecorder.Entry] = []
        // When this page is itself the layout of another template, that template's
        // fills come first. Its default slot was already consumed by the page's own
        // anonymous block, which is part of `loose`.
        if let outer = activeLayoutFrame {
            for (blockName, chain) in outer.fills where !blockName.isEmpty {
                fills[blockName] = chain + (fills[blockName] ?? [])
            }
        }
        fills[""] = [LayoutFill(content: .rendered(loose, parts: looseParts, origins: looseOrigins), origin: nil)]
        layoutFrames.append(LayoutFrame(depth: templatePathStack.count + 1, fills: fills))
        defer { layoutFrames.removeLast() }
        enterObservedLayoutCall(tag) // sync:
        origins?.reads?.expectsLayout = true // sync:
        defer { leaveObservedLayoutCall() } // sync:
        return try await renderInclude(template: InlineString(name), with: nil, as: nil, isRender: false,
                                       allowContextFallback: false, presetBindings: bindings)
    }

    /// `{% embed %}`: renders the partial like `render`; named blocks of the body
    /// fill its blocks and the rest fills its anonymous block. Slot content renders
    /// in the caller's scope.
    private func renderEmbed(_ tag: CustomTagNode) async throws -> String {
        let name = try await layoutTemplateName(tag)
        let bindings = try await layoutBindings(tag)
        let scope = LayoutCallerScope(state: context.saveState(), liquidBaseScopeDepth: liquidBaseScopeDepth,
                                      liquidLocalScopeDepth: liquidLocalScopeDepth,
                                      isolatedRenderDepth: isolatedRenderDepth)
        let origin = currentFillOrigin(scope: scope)
        var fills: [String: [LayoutFill]] = [:]
        var loose = ""
        // Blocks in the body fill slots; an anonymous one keeps its own content.
        let savedFrames = layoutFrames
        layoutFrames = []
        defer { layoutFrames = savedFrames }
        let partMark = partRecorder?.mark // sync:
        let originMark = origins?.mark // sync:
        for node in tag.body ?? [] {
            if case .customTag(let block) = node, block.definition.builtin == .block, !block.markup.isEmpty {
                fills[block.markup] = [LayoutFill(content: .nodes(block.body ?? []), origin: origin)]
                continue
            }
            loose += try await renderNode(node)
            try budget.output(loose)
        }
        let looseParts = partRecorder?.detach(from: partMark) ?? [] // sync: let looseParts: [PartRecorder.Entry] = []
        let looseOrigins = origins?.detach(from: originMark) ?? [] // sync: let looseOrigins: [OriginRecorder.Entry] = []
        fills[""] = [LayoutFill(content: .rendered(loose, parts: looseParts, origins: looseOrigins), origin: nil)]
        layoutFrames = savedFrames + [LayoutFrame(depth: templatePathStack.count + 1, fills: fills)]
        enterObservedLayoutCall(tag) // sync:
        defer { leaveObservedLayoutCall() } // sync:
        return try await renderInclude(template: InlineString(name), with: nil, as: nil, isRender: true,
                                       allowContextFallback: false, presetBindings: bindings)
    }

    /// `{% block %}`: the first fill for this name, or the block's own content.
    private func renderBlock(_ tag: CustomTagNode) async throws -> String {
        let own = tag.body ?? []
        if let chain = activeLayoutFrame?.fills[tag.markup], !chain.isEmpty {
            return try await renderLayoutFill(chain, at: 0, own: own)
        }
        return try await renderNodeListFast(own)
    }

    private func renderLayoutFill(_ chain: [LayoutFill], at index: Int, own: [ASTNode]) async throws -> String {
        try Task.checkCancellation()
        try budget.step()
        let fill = chain[index]
        let nodes: [ASTNode]
        switch fill.content {
        case .rendered(let text, let parts, let entries):
            _ = (parts, entries)
            try partRecorder?.splice(parts) // sync:
            origins?.splice(entries, byteCount: text.utf8.count, in: self) // sync:
            return text
        case .nodes(let content): nodes = content
        }
        // `{{ block.super }}` is the next fill, or the replaced block's own content,
        // rendered where that content was written.
        var superText: String?
        var superOrigins: [OriginRecorder.Entry]?
        _ = superOrigins
        if nodesReferenceVariable(named: "block", nodes) {
            // block.super is a value that may be output any number of times, or not
            // at all, so parts inside it are refused.
            partBarrier += 1
            defer { partBarrier -= 1 }
            let superMark = origins?.mark // sync:
            superText = index + 1 < chain.count
                ? try await renderLayoutFill(chain, at: index + 1, own: own)
                : try await renderNodeListFast(own)
            superOrigins = origins?.detach(from: superMark) // sync:
        }
        let savedPaths = templatePathStack
        let savedNames = diagnosticTemplateNameStack
        let savedFrames = layoutFrames
        let savedState = context.saveState()
        let savedDepths = (liquidBaseScopeDepth, liquidLocalScopeDepth, isolatedRenderDepth)
        let savedCallSites = origins?.callSites // sync:
        if let origin = fill.origin {
            origins?.callSites = origin.callSites // sync:
            templatePathStack = origin.templatePaths
            diagnosticTemplateNameStack = origin.diagnosticNames
            layoutFrames = origin.frames
            if let scope = origin.scope {
                context.restoreState(scope.state)
                liquidBaseScopeDepth = scope.liquidBaseScopeDepth
                liquidLocalScopeDepth = scope.liquidLocalScopeDepth
                isolatedRenderDepth = scope.isolatedRenderDepth
            }
        }
        defer {
            if let savedCallSites { origins?.callSites = savedCallSites } // sync:
            templatePathStack = savedPaths
            diagnosticTemplateNameStack = savedNames
            layoutFrames = savedFrames
            if fill.origin?.scope != nil {
                context.restoreState(savedState)
                (liquidBaseScopeDepth, liquidLocalScopeDepth, isolatedRenderDepth) = savedDepths
            }
        }
        guard let superText else { return try await renderNodeListFast(nodes) }
        if let superOrigins { context.pendingScopeOrigins = ["block": .captured(superOrigins)] } // sync:
        context.pushScope(["block": .record(["super": .string(superText)])])
        defer { context.popScope() }
        return try await renderNodeListFast(nodes)
    }
}

// MARK: - Generated synchronous variants
// Generated by Scripts/generate_sync_renderer.py from the async functions
// above. Do not edit by hand: change the async original and rerun the script.

extension Renderer {
    func renderLayoutTag(_ tag: CustomTagNode) throws -> String {
        try Task.checkCancellation()
        try budget.step()
        switch tag.definition.builtin {
        case .layout?: return try renderLayout(tag)
        case .embed?: return try renderEmbed(tag)
        case .part?: return try renderPart(tag)
        case .block?, nil: return try renderBlock(tag)
        }
    }

    private func renderPart(_ tag: CustomTagNode) throws -> String {
        guard partBarrier == 0 else {
            throw RenderError.tagError("part", underlying:
                "a part cannot render inside capture, ifchanged, an application tag or block.super content")
        }
        return try renderNodeListFast(tag.body ?? [])
    }

    private func layoutTemplateName(_ tag: CustomTagNode) throws -> String {
        guard let partial = tag.partial else {
            throw RenderError.tagError(tag.definition.name, underlying: "the template name is missing")
        }
        let value = systemPrimary(try evaluateExpression(partial))
        guard let name = value.stringValue else {
            throw RenderError.tagError(tag.definition.name, underlying: "the template name is not a string")
        }
        return name
    }

    private func layoutBindings(_ tag: CustomTagNode) throws -> RuntimeVariables {
        var bindings = RuntimeVariables()
        for argument in tag.namedArguments {
            bindings[argument.name] = try evaluateExpression(argument.value)
        }
        return bindings
    }

    private func renderLayout(_ tag: CustomTagNode) throws -> String {
        let name = try layoutTemplateName(tag)
        let bindings = try layoutBindings(tag)
        let origin = currentFillOrigin(scope: nil)
        var fills: [String: [LayoutFill]] = [:]
        var loose = ""
        for node in tag.body ?? [] {
            if case .customTag(let block) = node, block.definition.builtin == .block, !block.markup.isEmpty {
                fills[block.markup] = [LayoutFill(content: .nodes(block.body ?? []), origin: origin)]
                continue
            }
            loose += try renderNode(node)
            try budget.output(loose)
        }
        let looseParts: [PartRecorder.Entry] = []
        let looseOrigins: [OriginRecorder.Entry] = []
        // When this page is itself the layout of another template, that template's
        // fills come first. Its default slot was already consumed by the page's own
        // anonymous block, which is part of `loose`.
        if let outer = activeLayoutFrame {
            for (blockName, chain) in outer.fills where !blockName.isEmpty {
                fills[blockName] = chain + (fills[blockName] ?? [])
            }
        }
        fills[""] = [LayoutFill(content: .rendered(loose, parts: looseParts, origins: looseOrigins), origin: nil)]
        layoutFrames.append(LayoutFrame(depth: templatePathStack.count + 1, fills: fills))
        defer { layoutFrames.removeLast() }
        return try renderInclude(template: InlineString(name), with: nil, as: nil, isRender: false,
                                       allowContextFallback: false, presetBindings: bindings)
    }

    private func renderEmbed(_ tag: CustomTagNode) throws -> String {
        let name = try layoutTemplateName(tag)
        let bindings = try layoutBindings(tag)
        let scope = LayoutCallerScope(state: context.saveState(), liquidBaseScopeDepth: liquidBaseScopeDepth,
                                      liquidLocalScopeDepth: liquidLocalScopeDepth,
                                      isolatedRenderDepth: isolatedRenderDepth)
        let origin = currentFillOrigin(scope: scope)
        var fills: [String: [LayoutFill]] = [:]
        var loose = ""
        // Blocks in the body fill slots; an anonymous one keeps its own content.
        let savedFrames = layoutFrames
        layoutFrames = []
        defer { layoutFrames = savedFrames }
        for node in tag.body ?? [] {
            if case .customTag(let block) = node, block.definition.builtin == .block, !block.markup.isEmpty {
                fills[block.markup] = [LayoutFill(content: .nodes(block.body ?? []), origin: origin)]
                continue
            }
            loose += try renderNode(node)
            try budget.output(loose)
        }
        let looseParts: [PartRecorder.Entry] = []
        let looseOrigins: [OriginRecorder.Entry] = []
        fills[""] = [LayoutFill(content: .rendered(loose, parts: looseParts, origins: looseOrigins), origin: nil)]
        layoutFrames = savedFrames + [LayoutFrame(depth: templatePathStack.count + 1, fills: fills)]
        return try renderInclude(template: InlineString(name), with: nil, as: nil, isRender: true,
                                       allowContextFallback: false, presetBindings: bindings)
    }

    private func renderBlock(_ tag: CustomTagNode) throws -> String {
        let own = tag.body ?? []
        if let chain = activeLayoutFrame?.fills[tag.markup], !chain.isEmpty {
            return try renderLayoutFill(chain, at: 0, own: own)
        }
        return try renderNodeListFast(own)
    }

    private func renderLayoutFill(_ chain: [LayoutFill], at index: Int, own: [ASTNode]) throws -> String {
        try Task.checkCancellation()
        try budget.step()
        let fill = chain[index]
        let nodes: [ASTNode]
        switch fill.content {
        case .rendered(let text, let parts, let entries):
            _ = (parts, entries)
            return text
        case .nodes(let content): nodes = content
        }
        // `{{ block.super }}` is the next fill, or the replaced block's own content,
        // rendered where that content was written.
        var superText: String?
        var superOrigins: [OriginRecorder.Entry]?
        _ = superOrigins
        if nodesReferenceVariable(named: "block", nodes) {
            // block.super is a value that may be output any number of times, or not
            // at all, so parts inside it are refused.
            partBarrier += 1
            defer { partBarrier -= 1 }
            superText = index + 1 < chain.count
                ? try renderLayoutFill(chain, at: index + 1, own: own)
                : try renderNodeListFast(own)
        }
        let savedPaths = templatePathStack
        let savedNames = diagnosticTemplateNameStack
        let savedFrames = layoutFrames
        let savedState = context.saveState()
        let savedDepths = (liquidBaseScopeDepth, liquidLocalScopeDepth, isolatedRenderDepth)
        if let origin = fill.origin {
            templatePathStack = origin.templatePaths
            diagnosticTemplateNameStack = origin.diagnosticNames
            layoutFrames = origin.frames
            if let scope = origin.scope {
                context.restoreState(scope.state)
                liquidBaseScopeDepth = scope.liquidBaseScopeDepth
                liquidLocalScopeDepth = scope.liquidLocalScopeDepth
                isolatedRenderDepth = scope.isolatedRenderDepth
            }
        }
        defer {
            templatePathStack = savedPaths
            diagnosticTemplateNameStack = savedNames
            layoutFrames = savedFrames
            if fill.origin?.scope != nil {
                context.restoreState(savedState)
                (liquidBaseScopeDepth, liquidLocalScopeDepth, isolatedRenderDepth) = savedDepths
            }
        }
        guard let superText else { return try renderNodeListFast(nodes) }
        context.pushScope(["block": .record(["super": .string(superText)])])
        defer { context.popScope() }
        return try renderNodeListFast(nodes)
    }
}
