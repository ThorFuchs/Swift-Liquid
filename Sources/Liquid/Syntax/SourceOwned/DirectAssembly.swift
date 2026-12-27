// SPDX-License-Identifier: Apache-2.0
// Sole native assembly and validated compilation entry.

struct SODirectResult {
    let template: LiquidTemplate
    let tape: SOFrameTape
    let recoveries: [SPRecovery]
}

extension LiquidTemplate {
    fileprivate init(spDirectAST: ASTNode, calledFilters: Set<ScalarKey>, original: String,
                     mode: LiquidSyntaxMode, extensionProfile: LiquidExtensionProfile) {
        self.ast = spDirectAST
        self.calledFilters = calledFilters
        self.source = original
        self.syntaxMode = mode
        self.extensionProfile = extensionProfile
    }
}

// Diagnostic context is retained separately from executable payload authority.
// Only assembly can select an original complete frame and its parsed header.
private enum SODirectLexicalOwner {
    case output(SOFrameEvent)
    case tag(SOFrameEvent, name: String, rest: Range<Int>)
}

private enum SODirectBlockKind: String {
    case conditional = "if"
    case unless
    case capture
    case ifchanged
    case caseBlock = "case"
    case loop = "for"
    case table = "tablerow"
    case custom

    var unclosedMessage: String {
        "'\(rawValue)' tag was never closed"
    }
}

private enum SODirectDirective {
    case open(SODirectBlockKind), elsif, otherwise, when, close(SODirectBlockKind), ordinary

    init(_ name: String) {
        switch name {
        case "if": self = .open(.conditional)
        case "unless": self = .open(.unless)
        case "capture": self = .open(.capture)
        case "ifchanged": self = .open(.ifchanged)
        case "case": self = .open(.caseBlock)
        case "for": self = .open(.loop)
        case "tablerow": self = .open(.table)
        case "when": self = .when
        case "elsif": self = .elsif
        case "else": self = .otherwise
        case "endif": self = .close(.conditional)
        case "endunless": self = .close(.unless)
        case "endcapture": self = .close(.capture)
        case "endifchanged": self = .close(.ifchanged)
        case "endcase": self = .close(.caseBlock)
        case "endfor": self = .close(.loop)
        case "endtablerow": self = .close(.table)
        default: self = .ordinary
        }
    }
}

// Mutable conditional state belongs to one assembly invocation and never
// escapes into the immutable AST. Reference identity here avoids repeatedly
// copying branch arrays out of an enum payload on each appended child.
private final class SODirectConditionalState {
    enum Kind { case conditional, unless }
    let kind: Kind
    let condition: LiquidExpression
    var branches: [(LiquidExpression, [ASTNode], SourceSpan)] = []
    var activeCondition: LiquidExpression?
    var activeSpan = SourceSpan.unknown
    var activeNodes: [ASTNode] = []
    var elseNodes: [ASTNode]?
    var discarded = false

    init(kind: Kind, condition: LiquidExpression) {
        self.kind = kind
        self.condition = condition
    }

    func finishBranch() {
        if let condition = activeCondition {
            branches.append((condition, activeNodes, activeSpan))
            activeCondition = nil
            activeNodes = []
        }
    }
}

// Branch order is semantic: the renderer reevaluates the case expression
// for each .when and retains otherwise branches in their source order.
private final class SODirectCaseState {
    enum Phase { case prefix, matches([LiquidExpression]), otherwise }
    let value: LiquidExpression
    var phase: Phase = .prefix
    var branches: [CaseBranch] = []
    var whenSpan = SourceSpan.unknown

    init(value: LiquidExpression) { self.value = value }

    var hasBodyAuthority: Bool {
        switch phase {
        case .prefix: return false
        case .matches(let values): return !values.isEmpty
        case .otherwise: return true
        }
    }

    func finish(body: [ASTNode], budget: inout SPBudget) throws {
        switch phase {
        case .prefix: break
        case .matches(let values):
            // Charge the projected branch/child fanout BEFORE publishing
            // each entry. Repeated operands share immutable body storage,
            // but their eventual AST traversal must remain bounded.
            for value in values {
                try budget.step(.validation)
                var remaining = body.count
                while remaining > 0 {
                    let amount = min(remaining, 256)
                    try budget.step(.validation, by: amount)
                    remaining -= amount
                }
                branches.append(.when(value, body, whenSpan))
            }
        case .otherwise:
            try budget.step(.validation)
            branches.append(.otherwise(body))
        }
    }
}

private final class SODirectLoopState {
    let variable: InlineString
    let collection: LiquidExpression
    let params: ForParams
    var emptyNodes: [ASTNode]?

    init(variable: InlineString, collection: LiquidExpression, params: ForParams) {
        self.variable = variable
        self.collection = collection
        self.params = params
    }
}

// All block families share one source-order/ownership stack. The payload
// admits only the state appropriate to the specific grammar production.
// The tape has already authenticated the source; liquidParent is its frame
// identity, not a name or an outward-searchable delimiter.
private struct SODirectBlock {
    enum Content {
        case conditional(SODirectConditionalState)
        case capture(InlineString)
        case ifchanged
        case caseBlock(SODirectCaseState)
        case loop(SODirectLoopState)
        case table(InlineString, LiquidExpression, TableRowParams)
        case custom(LiquidTagDefinition, SODirectCustomMarkup)
    }

    let content: Content
    let opening: Int
    var openingSpan = SourceSpan.unknown
    let liquidParent: Int?
    var bodyStart: Int
    var lastEnd: Int
    var body: [ASTNode] = []

    var kind: SODirectBlockKind {
        switch content {
        case .conditional(let state): return state.kind == .conditional ? .conditional : .unless
        case .capture: return .capture
        case .ifchanged: return .ifchanged
        case .caseBlock: return .caseBlock
        case .loop: return .loop
        case .table: return .table
        case .custom: return .custom
        }
    }

    var unclosedMessage: String {
        if case .custom(let definition, _) = content { return "'\(definition.name)' tag was never closed" }
        return kind.unclosedMessage
    }

    mutating func append(_ node: ASTNode) {
        if case .conditional(let state) = content {
            if state.discarded { return }
            if state.elseNodes != nil { state.elseNodes!.append(node); return }
            if state.activeCondition != nil { state.activeNodes.append(node); return }
        }
        if case .caseBlock(let state) = content, !state.hasBodyAuthority { return }
        if case .loop(let state) = content, state.emptyNodes != nil {
            state.emptyNodes!.append(node)
            return
        }
        body.append(node)
    }

    mutating func finishCaseBranch(budget: inout SPBudget) throws {
        guard case .caseBlock(let state) = content else { throw SPFailure.invalidOwnership }
        try state.finish(body: body, budget: &budget)
        body.removeAll(keepingCapacity: false)
    }

    func completed(location: RenderLocation, budget: inout SPBudget) throws -> ASTNode {
        switch content {
        case .conditional(let state):
            state.finishBranch()
            if state.kind == .unless && state.branches.isEmpty {
                return .unless(condition: state.condition, then: body, else: state.elseNodes, location: location)
            }
            let initial: LiquidExpression = state.kind == .unless ? .unary(op: .not, expr: state.condition) : state.condition
            return .if(condition: initial, then: body, elsif: state.branches, else: state.elseNodes, location: location)
        case .capture(let name): return .capture(variable: name, body: body, span: openingSpan)
        case .ifchanged: return .ifchanged(body)
        case .caseBlock(let state):
            try state.finish(body: body, budget: &budget)
            return .case(value: state.value, branches: state.branches, span: openingSpan)
        case .loop(let state):
            var params = state.params
            params.bodyUsesLoopObject = nodesReferenceVariable(named: "forloop", body)
            return .for(variable: state.variable, in: state.collection, body: body,
                        empty: state.emptyNodes, params: params)
        case .table(let variable, let collection, var params):
            params.bodyUsesLoopObject = nodesReferenceVariable(named: "tablerowloop", body)
            return .tablerow(variable: variable, in: collection, body: body, params: params)
        case .custom(let definition, let markup):
            return .customTag(CustomTagNode(definition: definition, markup: markup.text, arguments: markup.arguments,
                                            namedArguments: markup.named, partial: markup.partial,
                                            partialTemplate: markup.partialTemplate, body: body, location: location))
        }
    }
}

/// The parsed markup of an application tag (ADR 0004).
private struct SODirectCustomMarkup {
    var text = ""
    var arguments: [LiquidExpression] = []
    var named: [(name: String, value: LiquidExpression)] = []
    var partial: LiquidExpression?
    var partialTemplate: [ASTNode]?
}


// Own the scanner's tape and budget together so a fresh budget cannot be
// substituted between the S1 text slice and S2 assembly. Consumption forbids
// reusing this invocation; neither type is a public runtime interface.
// Native S1/S2 path: the legacy framing adapter is never invoked.
// A rejected quote carries no tape and cannot reach direct assembly.
private enum SONativeFrameAdmission {
    case sealed(SOFrameTape)
    case rejectedOutputQuote(SORejectedOutputQuote)
    case rejectedDocBlock(SORejectedDocBlock)
    case rejectedLiquidLine(SORejectedLiquidLine)
    case rejectedDiagnostic(SONativeDiagnostic)
}

struct SONativeInvocation: ~Copyable {
    private let framing: SONativeFrameAdmission
    private let limits: LiquidLimits
    private let budget: SPBudget

    init(text: String, name: String, diagnosticIdentity: DiagnosticSourceIdentity = .anonymous,
         limits: LiquidLimits, workCeiling: Int? = nil, interpolatingTags: Set<String> = [],
         checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws {
        try limits.validate()
        try Task.checkCancellation()
        let admission = try SONativeSourceAdmission.admit(text, limit: limits.sourceBytes)
        var budget = SPBudget(bytes: admission.byteCount, ceiling: workCeiling, checkpoint: checkpoint)
        do {
            framing = .sealed(try SOFrameTape.nativeFraming(admission: admission, name: name,
                                                           diagnosticIdentity: diagnosticIdentity, limits: limits,
                                                           interpolatingTags: interpolatingTags, budget: &budget))
        } catch let error as SORejectedOutputQuote {
            framing = .rejectedOutputQuote(error)
        } catch let error as SORejectedDocBlock {
            framing = .rejectedDocBlock(error)
        } catch let error as SORejectedLiquidLine {
            framing = .rejectedLiquidLine(error)
        } catch let diagnostic as SONativeDiagnostic {
            framing = .rejectedDiagnostic(diagnostic)
        }
        self.limits = limits
        self.budget = budget
    }

    consuming func finish(mode: LiquidSyntaxMode, extensionProfile: LiquidExtensionProfile = .standard) throws -> SODirectResult {
        do { return try finishRetainingDiagnostics(mode: mode, extensionProfile: extensionProfile) }
        catch let diagnostic as SONativeDiagnostic { throw diagnostic.projected() }
    }

    // Internal integration seam: retain original typed rejection until the
    // caller selects its established projection. Operational errors pass through.
    consuming func finishRetainingDiagnostics(mode: LiquidSyntaxMode,
        extensionProfile: LiquidExtensionProfile = .standard) throws -> SODirectResult {
        switch framing {
        case .sealed(let tape):
            var parser = try SODirectAssembly(sealedTape: tape, mode: mode, extensionProfile: extensionProfile,
                                      limits: limits, budget: budget)
            return try parser.parseDirect(tape: tape, retainingDiagnostics: true)
        case .rejectedOutputQuote(let error):
            var remaining = budget
            throw try error.retainedDiagnostic(mode: mode, budget: &remaining)
        case .rejectedDocBlock(let error):
            var remaining = budget
            throw try error.retainedDiagnostic(mode: mode, budget: &remaining)
        case .rejectedLiquidLine(let error):
            var remaining = budget
            throw try error.retainedDiagnostic(budget: &remaining)
        case .rejectedDiagnostic(let diagnostic):
            try Task.checkCancellation()
            throw diagnostic
        }
    }
}

// The sole internal source compile entry. It retains the caller's exact
// logical source identity and returns only the native validated AST.
enum SONativeCompiler {
    static func compile(_ source: String, diagnosticIdentity: DiagnosticSourceIdentity,
                        mode: LiquidSyntaxMode, extensionProfile: LiquidExtensionProfile,
                        limits: LiquidLimits) throws -> (ast: ASTNode, calledFilters: Set<ScalarKey>) {
        let invocation = try SONativeInvocation(text: source, name: "source-owned",
            diagnosticIdentity: diagnosticIdentity, limits: limits,
            interpolatingTags: extensionProfile.interpolatingTagNames)
        let template = try invocation.finish(mode: mode, extensionProfile: extensionProfile).template
        var ast = template.ast
        if extensionProfile.hasLayouts { ast = try LayoutAssembly.assemble(ast, limits: limits) }
        if extensionProfile.hasParts { try PartAssembly.check(ast, limits: limits) }
        return (ast, template.calledFilters)
    }
}

// Native final validation: one iterative traversal integrates the existing
// node/expressions depth contract with the invocation's work budget. The same
// walk returns the application (non-standard) filter names the template calls,
// which decide whether a render may take the synchronous path.
enum SONativeASTValidation {
    static func validate(_ ast: ASTNode, limits: LiquidLimits, budget: inout SPBudget) throws -> Set<ScalarKey> {
        var calledFilters: Set<ScalarKey> = []
        var nodes: [(ASTNode, Int)] = []
        var expressions: [(LiquidExpression, Int)] = []
        // The root is visited first without a stack entry. Each stack gets
        // one allocation on its first entry for small templates (large ones
        // grow as before); text-only templates never allocate either.
        var root: (ASTNode, Int)? = (ast, 0)
        // Cancellation is polled every 64 items (and once at the end), as on
        // the synchronous render path, instead of per node and expression.
        var visited = 0
        while let (node, depth) = root.take() ?? nodes.popLast() {
            if visited & 63 == 0 { try Task.checkCancellation() }
            visited &+= 1
            guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
            try budget.step(.validation)
            func pushNode(_ child: ASTNode) throws {
                try budget.step(.validation)
                if depth + 1 < limits.nestingDepth, Self.isLeaf(child) {
                    // A leaf has nothing to visit: charge its visit now, as
                    // popping it would, instead of storing it on the stack.
                    if visited & 63 == 0 { try Task.checkCancellation() }
                    visited &+= 1
                    try budget.step(.validation)
                    return
                }
                if nodes.capacity == 0 { nodes.reserveCapacity(16) }
                nodes.append((child, depth + 1))
            }
            func pushNodes(_ children: [ASTNode]) throws {
                for child in children { try pushNode(child) }
            }
            func pushExpression(_ expression: LiquidExpression) throws {
                try budget.step(.validation)
                if expressions.capacity == 0 { expressions.reserveCapacity(16) }
                expressions.append((expression, 0))
            }

            // Preserve each stack's insertion order from ASTNode.children
            // and .expressions without flattening large child collections
            // before the associated work is charged. Node traversal still
            // finishes before any expression traversal.
            switch node {
            case .template(let body), .liquid(let body), .ifchanged(let body):
                try pushNodes(body)
            case .output(let expression, _), .echo(let expression, _), .assign(_, let expression, _):
                try pushExpression(expression)
            case .if(let condition, let body, let branches, let fallback, _):
                try pushNodes(body)
                try pushExpression(condition)
                for (condition, body, _) in branches {
                    try budget.step(.validation)
                    try pushNodes(body)
                    try pushExpression(condition)
                }
                if let fallback { try pushNodes(fallback) }
            case .unless(let condition, let body, let fallback, _):
                try pushNodes(body)
                if let fallback { try pushNodes(fallback) }
                try pushExpression(condition)
            case .case(let value, let branches, _):
                try pushExpression(value)
                for branch in branches {
                    try budget.step(.validation)
                    switch branch {
                    case .when(let expression, let body, _):
                        try pushNodes(body)
                        try pushExpression(expression)
                    case .otherwise(let body):
                        try pushNodes(body)
                    }
                }
            case .for(_, let collection, let body, let fallback, let params):
                try pushNodes(body)
                if let fallback { try pushNodes(fallback) }
                try pushExpression(collection)
                if let expression = params.limitExpression { try pushExpression(expression) }
                if let expression = params.offsetExpression { try pushExpression(expression) }
            case .tablerow(_, let collection, let body, let params):
                try pushNodes(body)
                try pushExpression(collection)
                if let expression = params.cols { try pushExpression(expression) }
                if let expression = params.limit { try pushExpression(expression) }
                if let expression = params.offset { try pushExpression(expression) }
            case .cycle(let group, let values, _):
                for value in values { try pushExpression(value) }
                if let group { try pushExpression(group) }
            case .capture(_, let body, _):
                try pushNodes(body)
            case .include(_, let reference, let bindings, _, _, _):
                try pushExpression(reference)
                if let bindings {
                    for value in bindings.storage.values { try pushExpression(value) }
                    if let expression = bindings.withExpression { try pushExpression(expression) }
                    if let expression = bindings.forExpression { try pushExpression(expression) }
                }
            case .customTag(let tag):
                if let body = tag.body { try pushNodes(body) }
                for expression in tag.expressions { try pushExpression(expression) }
            case .text, .increment, .decrement, .comment, .raw, .break, .continue:
                break
            }
        }

        while let (expression, depth) = expressions.popLast() {
            if visited & 63 == 0 { try Task.checkCancellation() }
            visited &+= 1
            guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
            try budget.step(.validation)
            func push(_ child: LiquidExpression) throws {
                try budget.step(.validation)
                expressions.append((child, depth + 1))
            }
            switch expression {
            case .binary(let left, _, let right), .unknownCondition(let left, _, let right),
                 .range(let left, let right), .access(let left, let right, _):
                try push(left)
                try push(right)
            case .unary(_, let value), .systemAccess(let value, _):
                try push(value)
            case .filtered(let value, let filters):
                try push(value)
                for filter in filters {
                    // Even a zero-argument filter is a bounded work item.
                    try budget.step(.validation)
                    // Standard names never reach an application filter.
                    if !filter.isStandard { calledFilters.insert(ScalarKey(filter.name.string)) }
                    for argument in filter.arguments { try push(argument) }
                    for argument in filter.namedArguments { try push(argument.value) }
                }
            case .literal, .variable:
                break
            case .call, .test:
                throw LiquidError.syntax(message: "Expression is outside standard Liquid", line: nil, column: nil)
            }
        }
        try Task.checkCancellation()
        return calledFilters
    }

    // Nodes without children or expressions: the walk only counts them.
    private static func isLeaf(_ node: ASTNode) -> Bool {
        switch node {
        case .text, .increment, .decrement, .comment, .raw, .break, .continue: return true
        default: return false
        }
    }
}

// The native direct assembly owns its state. It has no dependency on
// SPParser or an alternate framer. Both invocations and the historical
// adapter use this same assembly implementation.
private struct SODirectAssembly: SPAssemblyContext {
    let source: SPSourceBuffer
    let mode: LiquidSyntaxMode
    let extensionProfile: LiquidExtensionProfile
    let limits: LiquidLimits
    var budget: SPBudget
    let afterCompletion: (@Sendable () -> Void)?
    let conditionCheckpoint: (@Sendable (String, Int) -> Void)?
    let recoveryCheckpoint: (@Sendable (String, Int) -> Void)?
    let blockCheckpoint: (@Sendable (String, Int) -> Void)?
    var recoveries: [SPRecovery] = []
    private var conditionalTailGrant: SOConditionalTailGrant?

    // The budget is the invocation-owned budget returned by source admission
    // and framing. Only the sealed invocation can enter assembly.
    fileprivate init(sealedTape: SOFrameTape, mode: LiquidSyntaxMode,
                     extensionProfile: LiquidExtensionProfile = .standard,
                     limits: LiquidLimits, budget: SPBudget) throws {
        try limits.validate()
        try Task.checkCancellation()
        let source = sealedTape.sourceBuffer
        guard source.bytes.count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        self.source = source
        self.mode = mode
        self.extensionProfile = extensionProfile
        self.limits = limits
        self.budget = budget
        afterCompletion = nil
        conditionCheckpoint = nil
        recoveryCheckpoint = nil
        blockCheckpoint = nil
    }

    fileprivate mutating func parseDirect(tape: SOFrameTape, retainingDiagnostics: Bool) throws -> SODirectResult {
        do { return try assembleDirect(tape) }
        catch SPFailure.syntax(let message, let offset) {
            throw LiquidError.syntax(message: message, line: source.line(at: offset), column: source.column(at: offset))
        } catch let diagnostic as SONativeDiagnostic where !retainingDiagnostics {
            throw diagnostic.projected()
        }
    }

    private func retained(_ error: LexerError) -> SONativeDiagnostic {
        SONativeDiagnostic(sourceIdentity: source.identity.diagnosticIdentity, reason: .lexical(error))
    }

    private func retained(_ error: ParserError) -> SONativeDiagnostic {
        SONativeDiagnostic(sourceIdentity: source.identity.diagnosticIdentity, reason: .parser(error))
    }

    private mutating func assembleDirect(_ tape: SOFrameTape) throws -> SODirectResult {
        guard source.identity === tape.sourceBuffer.identity else { throw SPFailure.invalidOwnership }
        recoveries.removeAll(keepingCapacity: true)
        conditionalTailGrant = nil
        var nodes: [ASTNode] = []
        var statements: [ASTNode] = []
        var liquidParent: Int?
        var blocks: [SODirectBlock] = []
        // An open application block tag with a raw body: later frames are skipped
        // until its closing tag, and the body is the source text in between.
        var rawCustomBlock: (definition: LiquidTagDefinition, markup: SODirectCustomMarkup, bodyStart: Int,
                             trimLeading: Bool, opening: Int, location: RenderLocation)?
        func append(_ node: ASTNode) throws {
            if !blocks.isEmpty { try budget.step(.validation) }
            if let last = blocks.indices.last, blocks[last].liquidParent == liquidParent {
                blocks[last].append(node)
            } else if liquidParent != nil { statements.append(node) }
            else { nodes.append(node) }
        }
        for index in 0..<tape.partCount {
            try budget.step(.validation)
            let part = try tape.part(at: index)
            let frame = try tape.event(at: part.frame)
            if let pending = rawCustomBlock {
                guard part.role == .tag, frame.role == .tag, let range = frame.payload else { continue }
                let closing = plainTagName(range)
                guard closing.name == "end" + pending.definition.name else { continue }
                guard closing.restIsEmpty else {
                    throw SPFailure.syntax("'\(closing.name)' takes no markup", frame.complete.lowerBound)
                }
                var lower = pending.bodyStart, upper = frame.complete.lowerBound
                if pending.trimLeading { while lower < upper, Self.isSpace(source.bytes[lower]) { lower += 1 } }
                if frame.leftTrim { while upper > lower, Self.isSpace(source.bytes[upper - 1]) { upper -= 1 } }
                try budget.step(.validation, by: max(1, upper - lower))
                rawCustomBlock = nil
                try append(.customTag(CustomTagNode(definition: pending.definition, markup: pending.markup.text,
                    arguments: pending.markup.arguments, namedArguments: pending.markup.named,
                    partial: pending.markup.partial, partialTemplate: pending.markup.partialTemplate,
                    rawBody: String(decoding: source.bytes[lower..<upper], as: UTF8.self), location: pending.location)))
                continue
            }
            if let parent = liquidParent, frame.parent != parent {
                if let block = blocks.last, block.liquidParent == parent {
                    // The historical inner liquid parser has no public
                    // original-source opening token for this diagnostic.
                    throw LiquidError.syntax(message: block.unclosedMessage, line: nil, column: nil)
                }
                liquidParent = nil
                try append(.liquid(body: statements))
                statements.removeAll()
            }
            if let last = blocks.indices.last, blocks[last].liquidParent == liquidParent {
                guard frame.complete.lowerBound >= blocks[last].bodyStart,
                      frame.complete.lowerBound >= blocks[last].lastEnd else { throw SPFailure.invalidOwnership }
                blocks[last].lastEnd = frame.complete.upperBound
            }
            let body = frame.payload ?? frame.complete
            let opening = frame.complete.lowerBound
            switch part.role {
            case .text:
                let range = try tape.effectiveText(part: part, source: source)?.range ?? body
                try append(.text(source.value(range), SourceSpan(range)))
            case .raw:
                if let literal = try tape.liquidRawLiteral(part: part, source: source, budget: &budget) {
                    try append(.raw(literal, SourceSpan(body)))
                } else {
                    let range = try tape.effectiveText(part: part, source: source)?.range ?? body
                    try append(.raw(source.value(range), SourceSpan(range)))
                }
            case .opaque:
                if liquidParent == nil { try append(.comment) }
            case .output:
                let payload = try tape.ownedPayload(frame: part.frame, source: source, conditionalGrant: conditionalTailGrant)
                try append(.output(try directExpression(payload, allowEmpty: true,
                                                       lexicalOwner: .output(frame)), location: location(opening, end: frame.complete.upperBound)))
            case .tag, .statement:
                if let diagnostic = try tape.liquidNumericDiagnostic(part: part, source: source, budget: &budget) {
                    throw diagnostic
                }
                let payload = try tape.ownedPayload(frame: part.frame, source: source, conditionalGrant: conditionalTailGrant)
                let rootTag = frame.role == .tag && liquidParent == nil && blocks.isEmpty
                let parts = try tagParts(payload.range, rejectionMode: rootTag && !frame.rightTrim ? mode : nil,
                                         rejectionDepth: limits.nestingDepth)
                // The retained lexer maps elseif/else_if to the elsif token.
                // Only canonicalize that dispatch identity; preserve the
                // actual header span and spelling. Historical direct probes
                // retain their old policy.
                let dispatchName =                     SPExpressionReader.headerKeyword(parts.name) == "elsif" ? "elsif" : parts.name
                do {
                if let custom = extensionProfile.tag(named: dispatchName), let bodyKind = custom.body {
                    guard blocks.count + 1 < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                    try budget.step(.validation)
                    try Task.checkCancellation()
                    let markup = try customMarkup(custom, rest: parts.rest, opening: opening)
                    let tagLocation = location(opening, span: tagSpan(frame.complete), suppressErrorText: true)
                    if bodyKind == .raw {
                        guard frame.role == .tag, liquidParent == nil else {
                            throw SPFailure.syntax("Tag '\(custom.name)' has a raw body and cannot be used inside a liquid tag",
                                                   opening)
                        }
                        rawCustomBlock = (custom, markup, frame.complete.upperBound, frame.rightTrim, opening, tagLocation)
                    } else {
                        blocks.append(SODirectBlock(content: .custom(custom, markup), opening: opening,
                                                    openingSpan: tagSpan(frame.complete), liquidParent: liquidParent,
                                                    bodyStart: frame.complete.upperBound, lastEnd: frame.complete.upperBound))
                    }
                    continue
                }
                if dispatchName.utf8.count > 3, dispatchName.hasPrefix("end"),
                   let custom = extensionProfile.tag(named: String(dispatchName.dropFirst(3))), custom.body == .liquid {
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent,
                          case .custom(let open, _) = blocks[last].content, open.name == custom.name else {
                        throw SPFailure.syntax("Unexpected closing directive '\(dispatchName)'", opening)
                    }
                    try directHeaderEnd(payload.child(parts.rest, source: source))
                    try budget.step(.validation)
                    try Task.checkCancellation()
                    let block = blocks.removeLast()
                    if let enclosing = blocks.indices.last, blocks[enclosing].liquidParent == liquidParent {
                        blocks[enclosing].lastEnd = frame.complete.upperBound
                    }
                    let blockLocation = location(block.opening, span: block.openingSpan, suppressErrorText: true)
                    try append(block.completed(location: blockLocation, budget: &budget))
                    continue
                }
                switch SODirectDirective(dispatchName) {
                case .open(let kind):
                    guard blocks.count + 1 < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                    try budget.step(.validation)
                    blockCheckpoint?("open", opening)
                    try Task.checkCancellation()
                    blockCheckpoint?("header", opening)
                    try Task.checkCancellation()
                    let header = try payload.child(parts.rest, source: source)
                    let content: SODirectBlock.Content
                    switch kind {
                    case .conditional, .unless:
                        let value = try directCondition(header)
                        content = .conditional(SODirectConditionalState(
                            kind: kind == .conditional ? .conditional : .unless, condition: value))
                    case .capture:
                        content = .capture(try directCaptureTarget(header))
                    case .ifchanged:
                        try directHeaderEnd(header)
                        content = .ifchanged
                    case .caseBlock:
                        content = .caseBlock(SODirectCaseState(value: try directCaseValue(header)))
                    case .loop:
                        content = .loop(try directForHeader(header, opening: opening, span: tagSpan(frame.complete)))
                    case .table:
                        var (variable, collection, params) = try directTableHeader(header)
                        params.span = tagSpan(frame.complete)
                        content = .table(variable, collection, params)
                    case .custom:
                        throw SPFailure.invalidOwnership
                    }
                    blocks.append(SODirectBlock(content: content, opening: opening, openingSpan: tagSpan(frame.complete),
                                                liquidParent: liquidParent,
                                                bodyStart: frame.complete.upperBound, lastEnd: frame.complete.upperBound))
                case .elsif, .otherwise, .when:
                    // The current typed block alone grants branch authority.
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent else {
                        try rejectContextualDirective(dispatchName, parts: parts, frame: frame,
                            project: rootTag, fallback: "Unexpected branch directive")
                    }
                    try budget.step(.validation)
                    blockCheckpoint?("branch", opening)
                    try Task.checkCancellation()
                    blocks[last].bodyStart = frame.complete.upperBound
                    switch blocks[last].content {
                    case .conditional(let state):
                        guard dispatchName != "when" else {
                            try rejectContextualDirective(dispatchName, parts: parts, frame: frame,
                                project: blocks.count == 1 && liquidParent == nil,
                                fallback: "Unexpected branch directive")
                        }
                        if dispatchName == "else" {
                            if state.elseNodes != nil || state.discarded { state.discarded = true }
                            else { state.finishBranch(); state.elseNodes = [] }
                        } else if state.elseNodes != nil || state.discarded {
                            // Retain the previous conditional policy: validate
                            // the discarded header, but give it no AST authority.
                            _ = try directCondition(payload.child(parts.rest, source: source))
                            state.discarded = true
                        } else {
                            state.finishBranch()
                            state.activeCondition = try directCondition(payload.child(parts.rest, source: source))
                            state.activeSpan = tagSpan(frame.complete)
                        }
                    case .caseBlock(let state):
                        if dispatchName == "elsif" {
                            try rejectContextualDirective(dispatchName, parts: parts, frame: frame,
                                project: frame.role == .tag, fallback: "Unexpected branch directive")
                        }
                        try blocks[last].finishCaseBranch(budget: &budget)
                        let header = try payload.child(parts.rest, source: source)
                        if dispatchName == "when" {
                            state.phase = .matches(try directWhenHeader(header))
                            state.whenSpan = tagSpan(frame.complete)
                        } else {
                            try directHeaderEnd(header)
                            state.phase = .otherwise
                        }
                    case .loop(let state):
                        if dispatchName == "elsif" {
                            try rejectContextualDirective(dispatchName, parts: parts, frame: frame,
                                project: frame.role == .tag, fallback: "Unexpected branch directive")
                        }
                        guard dispatchName == "else", state.emptyNodes == nil else {
                            throw SPFailure.syntax("Unexpected branch directive", opening)
                        }
                        try directHeaderEnd(payload.child(parts.rest, source: source))
                        state.emptyNodes = []
                    case .capture, .ifchanged, .table, .custom:
                        throw SPFailure.syntax("Unexpected branch directive", opening)
                    }
                case .close(let kind):
                    if frame.role == .statement,
                       blocks.last?.liquidParent != liquidParent,
                       kind != .ifchanged {
                        // This orphan delimiter belongs to the original
                        // liquid body, not an outer executable block.
                        try budget.step(.validation)
                        throw LiquidError.syntax(message: "'\(dispatchName)' is not a valid delimiter for liquid tags. use %}",
                                                 line: nil, column: nil)
                    }
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent else {
                        try rejectContextualDirective(dispatchName, parts: parts, frame: frame,
                            project: rootTag, fallback: "Unexpected closing directive")
                    }
                    guard blocks[last].kind == kind else {
                        let conditional = blocks[last].kind == .conditional || blocks[last].kind == .unless
                        try rejectContextualDirective(dispatchName, parts: parts, frame: frame,
                            project: conditional && blocks.count == 1 && liquidParent == nil,
                            fallback: "Mismatched closing directive")
                    }
                    switch kind {
                    case .conditional, .unless:
                        // Preserve the existing reviewed conditional closing
                        // suffix policy; do not broaden it to other families.
                        try directInertClosingSuffix(payload)
                    case .capture, .ifchanged, .caseBlock, .loop, .table, .custom:
                        try directHeaderEnd(payload.child(parts.rest, source: source))
                    }
                    try budget.step(.validation)
                    blockCheckpoint?("close", opening)
                    try Task.checkCancellation()
                    let block = blocks.removeLast()
                    if let enclosing = blocks.indices.last, blocks[enclosing].liquidParent == liquidParent {
                        blocks[enclosing].lastEnd = frame.complete.upperBound
                    }
                    let blockLocation = location(block.opening, span: block.openingSpan, suppressErrorText: true)
                    let completed = try block.completed(location: blockLocation, budget: &budget)
                    try append(completed)
                case .ordinary:
                    let directConditional = blocks.count == 1 && liquidParent == nil &&
                        (blocks.last?.kind == .conditional || blocks.last?.kind == .unless)
                    try append(directStatement(parts, in: payload, frame: frame,
                                               plainUnknownDiagnostic: blocks.isEmpty,
                                               nativeSimpleMarkupDiagnostic: rootTag ||
                                                    (directConditional && frame.role == .tag)))
                }
                } catch let error as SPExpectedOutputToken {
                    if frame.role == .tag {
                        throw try projectOwnedExpectedToken(error, payload: payload,
                            owner: .tag(frame, name: parts.name, rest: parts.rest))
                    }
                    // Rewritten legacy liquid-body presentation has no
                    // verified original public context.
                    throw retained(ParserError.expectedToken(error.expected, got: error.got))
                } catch let error as LexerError {
                    if case .unexpectedCharacter = error, frame.role == .tag {
                        throw try projectOwnedLexical(error, payload: payload,
                            owner: .tag(frame, name: parts.name, rest: parts.rest))
                    }
                    throw retained(error)
                } catch let failure as SPFailure {
                    // Lexical precedence within an already rejected header.
                    if case .invalidOwnership = failure { throw failure }
                    // Legacy inner echo has no original comparison-token
                    // presentation. Retain the generic equality reason
                    // for the original double-equals token only.
                    if frame.role == .statement, parts.name == "echo",
                       case .syntax(let reason, let offset) = failure,
                       reason == "[:comparison, \"==\"] is not a valid expression",
                       parts.rest.contains(offset), parts.rest.upperBound - offset >= 2,
                       source.bytes[offset] == 61, source.bytes[offset + 1] == 61 {
                        throw SPFailure.syntax("Unexpected token: ==", offset)
                    }
                    if let lexical = try rejectedHeaderLexicalFailure(parts, owner: payload,
                                                                       innerLiquid: frame.role == .statement) {
                        if frame.role == .tag {
                            throw try projectOwnedLexical(lexical, payload: payload,
                                owner: .tag(frame, name: parts.name, rest: parts.rest))
                        }
                        // Rewritten legacy liquid-body diagnostics have
                        // no verified public original-source coordinates.
                        throw retained(lexical)
                    }
                    // Restore the existing original-header context for a
                    // locally observed lexical rejection. This is not a
                    // second scan for an earlier error: the failed reader
                    // supplies the exact offset and reason. No grammar,
                    // recovery, later owner or operational error is changed.
                    if frame.role == .tag, mode == .strict2, extensionProfile == .standard,
                       ["if", "unless", "elsif", "capture", "increment", "decrement"].contains(parts.name),
                       case .syntax(let reason, let offset) = failure,
                       parts.rest.contains(offset), Self.strict2RejectedMarkupByte(source.bytes[offset]) {
                        let character = Character(UnicodeScalar(source.bytes[offset]))
                        if reason == "Unexpected character \(character)" {
                            try budget.step(.validation)
                            try Task.checkCancellation()
                            throw try projectOwnedLexical(.unexpectedCharacter(character, position: offset),
                                payload: payload, owner: .tag(frame, name: parts.name, rest: parts.rest),
                                preservingUnmapped: failure)
                        }
                    }
                    throw failure
                }
            case .liquid:
                guard frame.payload != nil else { throw SPFailure.invalidOwnership }
                liquidParent = part.frame
            case .protected, .quoted, .nestedComment, .nestedRaw, .nestedDoc, .inertTag, .inlineComment:
                throw SPFailure.invalidOwnership
            }
        }
        if let parent = liquidParent {
            if let block = blocks.last, block.liquidParent == parent {
                throw LiquidError.syntax(message: block.unclosedMessage, line: nil, column: nil)
            }
            liquidParent = nil
            try append(.liquid(body: statements))
        }
        if let pending = rawCustomBlock {
            throw SPFailure.syntax("'\(pending.definition.name)' tag was never closed", pending.opening)
        }
        if let block = blocks.last {
            throw SPFailure.syntax(block.unclosedMessage, block.opening)
        }
        let ast = ASTNode.template(nodes)
        let calledFilters = try SONativeASTValidation.validate(ast, limits: limits, budget: &budget)
        try budget.step(.completion)
        afterCompletion?()
        try Task.checkCancellation()
        return SODirectResult(template: LiquidTemplate(spDirectAST: ast, calledFilters: calledFilters, original: source.text, mode: mode,
                                                       extensionProfile: extensionProfile),
                              tape: tape, recoveries: recoveries)
    }


    private mutating func directExpression(_ payload: SOOwnedPayload, allowEmpty: Bool = false,
                                           assignmentRHS: Bool = false,
                                           lexicalOwner: SODirectLexicalOwner? = nil) throws -> LiquidExpression {
        var expression = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                                extensionProfile: extensionProfile,
                                                depthLimit: limits.nestingDepth, budget: budget, completeOutput: allowEmpty,
                                                ownedLexicalDiagnostics: lexicalOwner != nil)
        let outcome: SPExpressionOutcome
        do {
            outcome = try expression.expression(allowEmpty: allowEmpty, assignmentRHS: assignmentRHS, checkpoint: recoveryCheckpoint)
            budget = expression.budget
        } catch {
            // Transfer consumed reader work before diagnostic projection.
            // Never overwrite the additional projection budget with defer.
            budget = expression.budget
            if let error = error as? LexerError {
                if case .unterminatedString = error { throw retained(error) }
                if let lexicalOwner {
                    throw try projectOwnedLexical(error, payload: payload, owner: lexicalOwner)
                }
                // The inner liquid assignment route has no original
                // diagnostic markup owner. Preserve the unmapped public
                // lexical error instead of attaching unrelated context.
                if assignmentRHS { throw retained(error) }
            }
            if let error = error as? SPRawOutputRejection, let lexicalOwner {
                throw try projectRawOutputRejection(error, payload: payload, owner: lexicalOwner)
            }
            if let error = error as? SPExpectedOutputToken, let lexicalOwner {
                throw try projectOwnedExpectedToken(error, payload: payload, owner: lexicalOwner)
            }
            throw error
        }
        switch outcome {
        case .success(let value): return value
        case .recovered(let value, let witnesses):
            for witness in witnesses {
                guard witness.span.start.identity === source.identity,
                      payload.range.lowerBound <= witness.span.range.lowerBound,
                      witness.span.range.upperBound <= payload.range.upperBound else { throw SPFailure.invalidOwnership }
            }
            if let grant = expression.conditionalGrant {
                guard conditionalTailGrant == nil else { throw SPFailure.invalidOwnership }
                conditionalTailGrant = grant
            }
            recoveries.append(contentsOf: witnesses)
            return value
        case .rejected(let failure):
            if case .invalidOwnership = failure { throw failure }
            // Strict output has no dollar-junk recovery. A definite
            // original lexical error in the same rejected owner takes
            // precedence over a parser-token error, including comma.
            if mode != .lax, extensionProfile == .standard,
               let lexicalOwner, case .output = lexicalOwner,
               let lexical = try rejectedOutputLexicalFailure(payload) {
                throw try projectOwnedLexical(lexical, payload: payload, owner: lexicalOwner)
            }
            throw failure
        }
    }

    private mutating func rejectedOutputLexicalFailure(_ payload: SOOwnedPayload) throws -> LexerError? {
        var quote: UInt8?
        for position in payload.range {
            try budget.step(.validation)
            let byte = source.bytes[position]
            if let active = quote {
                if byte == active { quote = nil }
                continue
            }
            if byte == 34 || byte == 39 { quote = byte; continue }
            // Strict2's lexer rejects these original unquoted bytes even
            // after an earlier grammar error in the same complete output.
            // Keep strict's existing dollar/hash policy; do not recover.
            if byte == 36 || byte == 35 ||
                (mode == .strict2 && Self.strict2RejectedMarkupByte(byte)) {
                try Task.checkCancellation()
                return .unexpectedCharacter(Character(UnicodeScalar(byte)), position: position)
            }
        }
        return nil
    }

    // Reuse the production diagnostic byte owner and public projection.
    // This is a rejection-only path, not a second lexer. For this increment,
    // map only when the original sealed frame agrees with the legacy
    // diagnostic context's first raw delimiter/brace boundary. Ambiguous
    // contexts remain unmapped; never search for another frame.
    private mutating func projectOwnedLexical(_ error: LexerError, payload: SOOwnedPayload,
                                              owner: SODirectLexicalOwner,
                                              preservingUnmapped failure: SPFailure? = nil) throws -> SONativeDiagnostic {
        guard case .unexpectedCharacter(let character, let offset, _) = error,
              payload.range.contains(offset) else { throw SPFailure.invalidOwnership }
        guard let frame = try ownedDiagnosticFrame(payload: payload, owner: owner,
                                                  spellingBytes: character.utf8.count) else {
            if let failure { throw failure }
            return retained(error)
        }
        let origin = try DiagnosticSourceSnapshot(admittedUTF8: source.bytes, identity: source.identity.diagnosticIdentity)
            .unexpectedCharacter(character, at: offset, frame: frame)
        // The local parser rejection already has its original offset.
        // Do not replace it with an unproved excerpt or remove that point
        // merely because the historical markup presentation is ambiguous.
        if let failure {
            guard case .resolved = origin else { throw failure }
        }
        return retained(LexerError.unexpectedCharacter(character, position: offset, origin: origin))
    }

    // Separate terminal raw-lexer diagnostics from the actual quote-aware
    // frame. The first raw close is a presentation-only extent, not a
    // replacement tape owner. No recovery or later payload is minted.
    private mutating func projectRawOutputRejection(_ error: SPRawOutputRejection,
        payload: SOOwnedPayload, owner: SODirectLexicalOwner) throws -> SONativeDiagnostic {
        guard mode == .lax, case .output(let event) = owner,
              event.role == .output, event.parent == nil, event.protection == .none,
              event.payload == payload.range, error.point.identity === source.identity,
              payload.range.contains(error.point.offset) else { throw SPFailure.invalidOwnership }
        let bytes = source.bytes, offset = error.point.offset
        switch error.reason {
        case .dashPipeTail(let delimiter, let pipe):
            // In the retained lexer the closing quote of the discarded
            // prefix is now an opening quote. It scans through the raw
            // close and literal suffix. Prove only a nonempty plain ASCII
            // suffix without a matching quote or any structural marker.
            let end = event.complete.upperBound
            guard !event.rightTrim, bytes[offset] == delimiter,
                  payload.range.contains(pipe), pipe < offset, bytes[pipe] == 124,
                  end < bytes.count, bytes[end - 2] == 125, bytes[end - 1] == 125 else {
                throw SPFailure.invalidOwnership
            }
            // The raw dash scanner stops at the pipe, making the former
            // closing quote an opening quote. In the retained lexer a
            // string can cross the physical raw close. If it stays unclosed,
            // the rejection is terminal regardless of later frame shapes.
            // If it closes only in the terminal text tail, no output close
            // follows and the original output itself is unterminated.
            var matched = false
            for index in end..<bytes.count {
                try budget.step(.validation)
                if matched {
                    guard isASCIISpace(bytes[index]) else {
                        throw SPFailure.unsupported("quoted pipe in leading dash prefix", pipe)
                    }
                } else if bytes[index] == delimiter {
                    matched = true
                }
            }
            try Task.checkCancellation()
            return retained(LexerError.unterminatedString(position: matched ? event.complete.lowerBound : offset))
        case .pairedBrace(let rawClose):
            let start = event.complete.lowerBound
            guard !event.leftTrim, !event.rightTrim, bytes[offset] == 123,
                  offset + 1 < rawClose, bytes[offset + 1] == 123,
                  rawClose + 1 < payload.range.upperBound,
                  bytes[rawClose] == 125, bytes[rawClose + 1] == 125 else {
                throw SPFailure.unsupported("ambiguous lax filter quote fragment", offset)
            }
            for index in payload.range.lowerBound..<rawClose {
                try budget.step(.validation)
                if bytes[index] == 125 || (bytes[index] == 123 && bytes[index + 1] == 37) {
                    throw SPFailure.unsupported("ambiguous lax filter quote fragment", offset)
                }
            }
            let frame = DiagnosticSourceFrame(construct: start..<(rawClose + 2),
                markup: payload.range.lowerBound..<rawClose, anchor: start,
                presentation: .outputMarkup, header: nil, headerSpelling: nil)
            for count in [start, frame.markup.count, 1] {
                var remaining = count
                while remaining > 0 {
                    let step = min(remaining, 256)
                    try budget.step(.validation, by: step); remaining -= step
                }
            }
            let origin = try DiagnosticSourceSnapshot(admittedUTF8: bytes, identity: source.identity.diagnosticIdentity)
                .unexpectedCharacter("{", at: offset, frame: frame)
            guard case .resolved = origin else { throw SPFailure.invalidOwnership }
            try Task.checkCancellation()
            return retained(LexerError.unexpectedCharacter("{", position: offset, origin: origin))
        }
    }

    private mutating func projectOwnedExpectedToken(_ error: SPExpectedOutputToken, payload: SOOwnedPayload,
                                                   owner: SODirectLexicalOwner) throws -> SONativeDiagnostic {
        let event: SOFrameEvent
        let expectedEnd: TokenType
        switch owner {
        case .output(let output): event = output; expectedEnd = .variableEnd
        case .tag(let tag, _, _): event = tag; expectedEnd = .tagEnd
        }
        guard let original = event.payload,
              original.lowerBound <= payload.range.lowerBound, payload.range.upperBound <= original.upperBound,
              error.point.identity === source.identity,
              [.rightBracket, .rightParen, .range].contains(error.expected) else { throw SPFailure.invalidOwnership }
        let atEnd = error.got == expectedEnd
        let offset: Int
        if atEnd {
            guard error.point.offset == original.upperBound else { throw SPFailure.invalidOwnership }
            offset = event.complete.upperBound - 2
        } else {
            guard payload.range.contains(error.point.offset) else { throw SPFailure.invalidOwnership }
            offset = error.point.offset
        }
        let spelling: String
        switch error.got {
        case .variableEnd, .tagEnd, .filter, .comma, .rightParen, .rightBracket,
             .leftParen, .leftBracket, .colon, .dot, .range, .question, .identifier:
            spelling = error.got.sourceLexeme
        default:
            return retained(ParserError.expectedToken(error.expected, got: error.got))
        }
        guard let frame = try ownedDiagnosticFrame(payload: payload, owner: owner,
                                                   spellingBytes: spelling.utf8.count) else {
            return retained(ParserError.expectedToken(error.expected, got: error.got))
        }
        let origin = try DiagnosticSourceSnapshot(admittedUTF8: source.bytes, identity: source.identity.diagnosticIdentity)
            .expectedToken(spelling, at: offset, frame: frame, atMarkupEnd: atEnd)
        return retained(ParserError.expectedToken(error.expected, got: error.got, origin: origin))
    }

    // The existing lexical and parser-token projections share exactly one
    // original frame selection, ambiguity check, and diagnostic work budget.
    // Nil means the original context is not safely mappable.
    private mutating func ownedDiagnosticFrame(payload: SOOwnedPayload, owner: SODirectLexicalOwner,
                                               spellingBytes: Int) throws -> DiagnosticSourceFrame? {
        let event: SOFrameEvent
        let variable: Bool
        let tag: String?
        let rest: Range<Int>?
        switch owner {
        case .output(let frame):
            event = frame; variable = true; tag = nil; rest = nil
        case .tag(let frame, let name, let markup):
            event = frame; variable = false; tag = name; rest = markup
        }
        let full = event.complete
        guard event.protection == .none, event.parent == nil,
              event.role == (variable ? .output : .tag),
              full.count >= 4, source.span(full.lowerBound, full.upperBound) != nil,
              let body = event.payload,
              body.lowerBound <= payload.range.lowerBound, payload.range.upperBound <= body.upperBound else {
            throw SPFailure.invalidOwnership
        }
        let bytes = source.bytes
        let end = full.upperBound - 2
        let close: UInt8 = variable ? 125 : 37
        guard bytes[full.lowerBound] == 123, bytes[full.lowerBound + 1] == (variable ? 123 : 37),
              bytes[end] == close, bytes[end + 1] == 125 else {
            throw SPFailure.invalidOwnership
        }
        for index in (full.lowerBound + 2)..<end {
            try budget.step(.validation)
            if (bytes[index] == close && bytes[index + 1] == 125) ||
                (variable && (bytes[index] == 125 || (bytes[index] == 123 && bytes[index + 1] == 37))) {
                return nil
            }
        }
        var lower = body.lowerBound, upper = body.upperBound, anchor = full.lowerBound
        var presentation: DiagnosticContextPresentation = .outputMarkup
        var header: Range<Int>?
        if let tag, let rest {
            guard rest.upperBound == upper, rest.lowerBound >= lower,
                  tag.utf8.count <= rest.lowerBound - lower else { throw SPFailure.invalidOwnership }
            header = (rest.lowerBound - tag.utf8.count)..<rest.lowerBound
            lower = rest.lowerBound
            func legacySpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
            while lower < upper && legacySpace(bytes[lower]) {
                try budget.step(.validation); lower += 1
            }
            anchor = lower
            if tag != "echo" {
                presentation = tag == "when" ? .reasonOnly : .markup
                while lower < upper && (bytes[lower] == 0 || legacySpace(bytes[lower])) {
                    try budget.step(.validation); lower += 1
                }
                while upper > lower && (bytes[upper - 1] == 0 || legacySpace(bytes[upper - 1])) {
                    try budget.step(.validation); upper -= 1
                }
            }
        }
        // DiagnosticSourceSnapshot validates spelling, source boundaries,
        // construct/header ranges and computes the established LF/scalar
        // anchor. Charge its prefix scan and context materialization up front
        // in bounded chunks (once, only on the rejected invocation).
        let frame = DiagnosticSourceFrame(construct: full, markup: lower..<upper,
            anchor: anchor, presentation: presentation, header: header, headerSpelling: tag)
        for count in [anchor, upper - lower, header?.count ?? 0, spellingBytes] {
            var remaining = count
            while remaining > 0 {
                let step = min(remaining, 256)
                try budget.step(.validation, by: step)
                remaining -= step
            }
        }
        try Task.checkCancellation()
        // Logical identity was supplied at admission, never inferred from
        // the experimental SPSourceIdentity label or reconstructed markup.
        return frame
    }

    // The pinned strict2 lexer rejects these punctuation bytes outside
    // a quoted literal. Used only on a terminal grammar-rejection path.
    private static func strict2RejectedMarkupByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 36, 38, 42, 59, 64, 92, 94, 96, 126: return true
        default: return false
        }
    }

    // Rejection-only lexical precedence over the complete already-owned
    // header. Quoted bytes never participate. No source outside the owner
    // is searched and no alternate grammar is invoked.
    private mutating func rejectedHeaderLexicalFailure(_ parts: TagParts,
                                                        owner: SOOwnedPayload,
                                                        innerLiquid: Bool) throws -> LexerError? {
        let caseFamily = parts.name == "case" || parts.name == "when"
        let innerEcho = innerLiquid && parts.name == "echo"
        guard caseFamily || innerEcho || mode == .strict2 else { return nil }
        guard owner.range.lowerBound <= parts.rest.lowerBound,
              owner.range.upperBound == parts.rest.upperBound else { throw SPFailure.invalidOwnership }
        var lower = parts.rest.lowerBound
        if parts.name == "assign" {
            // The assignment target has its own raw-token precheck.
            // A hash inside that original target is not a header hash
            // token; only scan subsequent markup for lexical precedence.
            try skipSpace(&lower, end: parts.rest.upperBound, phase: .validation)
            while lower < parts.rest.upperBound {
                try budget.step(.validation)
                let byte = source.bytes[lower]
                if isASCIISpace(byte) || byte == 61 { break }
                lower += 1
            }
        }
        // Strict2 standard headers with expression grammar share the
        // same invalid-byte precedence as output. Other tag families and
        // the extension profile retain their existing policy.
        let strict2ExpressionHeader = mode == .strict2 && extensionProfile == .standard &&
            ["assign", "case", "when", "cycle", "echo", "for", "include", "render", "tablerow"].contains(parts.name)
        var quote: UInt8?
        for position in lower..<parts.rest.upperBound {
            try budget.step(.validation)
            let byte = source.bytes[position]
            if let active = quote {
                if byte == active { quote = nil }
                continue
            }
            if byte == 34 || byte == 39 { quote = byte; continue }
            if ((caseFamily || innerEcho) && (byte == 38 || byte == 92)) ||
                (mode == .strict2 && byte == 35) ||
                (strict2ExpressionHeader && Self.strict2RejectedMarkupByte(byte)) {
                try Task.checkCancellation()
                return .unexpectedCharacter(Character(UnicodeScalar(byte)), position: position)
            }
        }
        return nil
    }

    private mutating func directCondition(_ payload: SOOwnedPayload) throws -> LiquidExpression {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        let value: LiquidExpression
        do { value = try reader.condition(checkpoint: conditionCheckpoint); budget = reader.budget }
        catch { budget = reader.budget; throw error }
        try validateConditionWork(value)
        return value
    }

    private mutating func directCaseValue(_ payload: SOOwnedPayload) throws -> LiquidExpression {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        let value = try reader.headerCaseOperand()
        if mode != .strict2 { try reader.headerDiscardRemainder() }
        try reader.requireHeaderEnd()
        return value
    }

    private mutating func directWhenHeader(_ payload: SOOwnedPayload) throws -> [LiquidExpression] {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        var values = [try reader.headerCaseOperand()]
        var invalidAnd = false
        while true {
            if try reader.headerConsume(44) {}
            else if try reader.headerConsumeWord("or") {}
            else if try reader.headerConsumeWord("and") { invalidAnd = true }
            else { break }
            values.append(try reader.headerCaseOperand())
        }
        if invalidAnd && mode == .strict2 {
            throw SPFailure.syntax("Invalid value for parameter 'when' (expected comma or or)", reader.headerOffset)
        }
        if mode != .strict2 { try reader.headerDiscardRemainder() }
        try reader.requireHeaderEnd()
        return invalidAnd ? [] : values
    }

    private mutating func directForHeader(_ payload: SOOwnedPayload, opening: Int, span: SourceSpan) throws -> SODirectLoopState {
        let blockLocation = location(opening, span: span, suppressErrorText: true)
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        let variable = try reader.headerIdentifier()
        guard try reader.headerConsumeWord("in") else {
            if mode == .strict2 {
                throw SPFailure.syntax("For loops require an 'in' clause", reader.headerOffset)
            }
            try reader.headerUnexpected()
        }
        let collection = try reader.headerExpression()
        var limit: Int?
        var offset: Int?
        var limitExpression: LiquidExpression?
        var offsetExpression: LiquidExpression?
        var offsetContinue = false
        var reversed = false
        var reversedMayAppear = true
        let invalid = "Invalid attribute in for loop. Valid attributes are limit and offset"
        if try reader.headerConsume(44) {
            reversedMayAppear = false
            if mode != .lax, try reader.headerPeek() == nil {
                throw SPFailure.syntax(invalid, reader.headerOffset)
            }
        }
        while let name = try reader.headerAttributeName() {
            let at = reader.headerOffset
            guard name.equals("limit") || name.equals("offset") || name.equals("reversed") else {
                if mode == .strict2 { throw SPFailure.syntax(invalid, at) }
                break
            }
            _ = try reader.headerIdentifier()
            if name.equals("reversed") {
                if !reversedMayAppear && mode != .lax { throw SPFailure.syntax(invalid, at) }
                if reversedMayAppear { reversed = true }
                reversedMayAppear = false
                continue
            }
            reversedMayAppear = false
            guard try reader.headerConsume(58) else { try reader.headerUnexpected() }
            // The final occurrence replaces ALL earlier representations,
            // including static, dynamic and offset:continue.
            if name.equals("limit") { limit = nil; limitExpression = nil }
            else { offset = nil; offsetExpression = nil; offsetContinue = false }

            if name.equals("offset"), try reader.headerConsumeWord("continue") {
                offsetContinue = true
            } else {
                let value = try reader.headerOperand().expression
                let integer: Int?
                switch value {
                // Loop limits and offsets are counts: parsed in the Int64 domain,
                // then clamped to the native count type.
                case .literal(.string(let spelling)): integer = Int64(spelling.string)?.clampedCount
                case .literal(let literal): integer = literal.parameterInteger?.clampedCount
                default: integer = nil
                }
                if let integer {
                    if name.equals("limit") { limit = integer } else { offset = integer }
                } else {
                    switch value {
                    case .variable, .access:
                        if name.equals("limit") { limitExpression = value } else { offsetExpression = value }
                    default: try reader.headerUnexpected()
                    }
                }
            }
            if try reader.headerConsume(44), mode != .lax, try reader.headerPeek() == nil {
                throw SPFailure.syntax(invalid, reader.headerOffset)
            }
        }
        try reader.requireHeaderEnd()
        let params = ForParams(limit: limit, offset: offset, offsetContinue: offsetContinue,
                               reversed: reversed, limitExpression: limitExpression,
                               offsetExpression: offsetExpression, renderLocation: blockLocation)
        return SODirectLoopState(variable: variable, collection: collection, params: params)
    }

    private mutating func directTableHeader(_ payload: SOOwnedPayload) throws -> (InlineString, LiquidExpression, TableRowParams) {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        let variable = try reader.headerIdentifier()
        guard try reader.headerConsumeWord("in") else {
            if mode == .strict2 {
                throw SPFailure.syntax("For loops require an 'in' clause", reader.headerOffset)
            }
            try reader.headerUnexpected()
        }
        let collection = try reader.headerExpression()
        var cols: LiquidExpression?
        var limit: LiquidExpression?
        var offset: LiquidExpression?
        _ = try reader.headerConsume(44)
        while try reader.headerPeek() != nil {
            guard let name = try reader.headerAttributeName() else {
                if mode == .strict2 { break }
                try reader.headerDiscardLexeme()
                continue
            }
            let at = reader.headerOffset
            guard name.equals("cols") || name.equals("limit") || name.equals("offset") || name.equals("range") else {
                if mode == .strict2 {
                    throw SPFailure.syntax("Invalid attribute '\(name.string)' in tablerow loop. Valid attributes are cols, limit, offset, and range", at)
                }
                try reader.headerDiscardLexeme()
                continue
            }
            _ = try reader.headerIdentifier()
            guard try reader.headerConsume(58) else {
                if mode == .strict2 { try reader.headerUnexpected() }
                continue
            }
            let value = try reader.headerOperand().expression
            if name.equals("cols") { cols = value }
            else if name.equals("limit") { limit = value }
            else if name.equals("offset") { offset = value }
            // The retained grammar parses range: but the renderer ignores it.
            _ = try reader.headerConsume(44)
        }
        try reader.requireHeaderEnd()
        return (variable, collection, TableRowParams(cols: cols, limit: limit, offset: offset))
    }

    private mutating func directCaptureTarget(_ payload: SOOwnedPayload) throws -> InlineString {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        let name = try reader.headerCaptureTarget()
        try reader.requireHeaderEnd()
        return name
    }

    private mutating func directHeaderEnd(_ payload: SOOwnedPayload) throws {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        try reader.requireHeaderEnd()
    }

    // The pinned outer assign lexer takes a single raw target token up to
    // whitespace or '='. The unanchored VariableSignature precheck admits
    // its final matching suffix. This rule belongs only to assignment targets:
    // it grants no expression, filter, system-property or frame authority.
    private mutating func directAssignmentTarget(_ header: SOOwnedPayload, innerLiquid: Bool = false) throws -> (InlineString, Range<Int>) {
        let end = header.range.upperBound
        var position = header.range.lowerBound
        try skipSpace(&position, end: end, phase: .expression)
        let rawStart = position
        var digitsOnly = true
        while position < end {
            try budget.step(.expression)
            let byte = source.bytes[position]
            if isASCIISpace(byte) || byte == 61 { break }
            digitsOnly = digitsOnly && (48...57).contains(byte)
            position += 1
        }
        let rawEnd = position
        let invalid = "Syntax Error in 'assign' - Valid syntax: assign [var] = [source]"
        guard rawStart < rawEnd else {
            if innerLiquid && rawStart == end {
                throw LiquidError.syntax(message: invalid, line: nil, column: nil)
            }
            throw SPFailure.syntax(invalid, rawStart)
        }

        // Match the retained strict2 digit-leading token admission before
        // applying the suffix precheck. No numeric conversion is involved.
        if mode == .strict2, source.value(rawStart..<rawEnd).string.first?.isNumber == true {
            throw SPFailure.syntax(digitsOnly ? "Expected id but found number" : "Expected identifier", rawStart)
        }
        // The retained lexer admits one raw token; its trailing predicate
        // rejection precedes the signature precheck (except lone strict2 ?).
        if source.bytes[rawEnd - 1] == 63 {
            if mode == .strict2, rawEnd - rawStart == 1 {
                throw SPFailure.syntax(invalid, rawStart)
            }
            let raw = source.value(rawStart..<rawEnd)
            throw SPFailure.syntax("Unexpected token: identifier(\(raw))", rawStart)
        }
        try Task.checkCancellation()
        func signature(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) ||
                (48...57).contains(byte) || byte == 95 || byte == 45 ||
                byte == 46 || byte == 91 || byte == 93
        }
        var start = rawEnd
        while start > rawStart {
            try budget.step(.expression)
            var cursor = start
            if source.bytes[cursor - 1] == 41 { cursor -= 1 }
            guard cursor > rawStart else { break }
            try budget.step(.expression)
            guard signature(source.bytes[cursor - 1]) else { break }
            cursor -= 1
            if cursor > rawStart {
                try budget.step(.expression)
                if source.bytes[cursor - 1] == 40 { cursor -= 1 }
            }
            start = cursor
        }
        guard start < rawEnd else { throw SPFailure.syntax(invalid, rawStart) }
        if mode == .strict2 {
            let first = source.bytes[start]
            try budget.step(.expression)
            guard (65...90).contains(first) || (97...122).contains(first) || first == 95 else {
                throw SPFailure.syntax("Expected identifier", start)
            }
            for index in start..<rawEnd {
                try budget.step(.expression)
                let byte = source.bytes[index]
                guard signature(byte), byte != 46, byte != 91, byte != 93 else {
                    throw SPFailure.syntax(invalid, index)
                }
            }
        }
        try skipSpace(&position, end: end, phase: .expression)
        guard position < end, source.bytes[position] == 61 else {
            if innerLiquid && position == end {
                throw LiquidError.syntax(message: invalid, line: nil, column: nil)
            }
            if mode == .strict2, position < end {
                let reason: String
                switch source.bytes[position] {
                case 93: reason = "Expected id but found close_square"
                case 91: reason = "Expected id but found open_square"
                case 45: reason = "Expected id but found dash"
                case 46: reason = "Expected id but found dot"
                case 48...57: reason = "Expected id but found number"
                default: reason = invalid
                }
                throw SPFailure.syntax(reason, position)
            }
            throw SPFailure.syntax("Expected assignment '='", position)
        }
        try budget.step(.expression)
        try Task.checkCancellation()
        if mode == .strict2, position + 1 < end, source.bytes[position + 1] == 61 {
            try budget.step(.expression)
            var rhs = position + 2
            try skipSpace(&rhs, end: end, phase: .expression)
            if rhs < end, source.bytes[rhs] == 61 {
                throw SPFailure.syntax("Unexpected character =", rhs)
            }
        }
        return (source.value(start..<rawEnd), (position + 1)..<end)
    }

    // Rejection-only proof for an empty header or one simple complete
    // lexeme. No semantic reading of unknown-tag markup, no new payload.
    // More complex lexical precedence and discarded-case ownership stay open.
    private mutating func hasSimpleRejectionMarkup(_ range: Range<Int>, allowFilterTail: Bool = false,
                                                    platformExclusion: Bool = false) throws -> Bool {
        var position = range.lowerBound
        let end = range.upperBound
        try skipSpace(&position, end: end, phase: .expression)
        if position == end { return true }
        let first = source.bytes[position]
        if identifierStart(first) {
            let bytes = source.bytes[position..<end]
            guard let prefix = try SOFilterNameGrammar.scan(bytes, charge: {
                try budget.step(.expression)
            }) else { return false }
            position += prefix.byteCount
            if platformExclusion, end - position >= 2,
               source.bytes[position] == 40, source.bytes[position + 1] == 41 {
                try budget.step(.expression, by: 2)
                position += 2
            }
        } else if first == 34 || first == 39 {
            position += 1
            while position < end {
                try budget.step(.expression)
                let byte = source.bytes[position]
                if byte == first { break }
                guard (65...90).contains(byte) || (97...122).contains(byte) ||
                        (48...57).contains(byte) || byte == 95 || byte == 45 || byte == 32 ||
                        (platformExclusion && byte == 46) else { return false }
                position += 1
            }
            guard position < end else { return false }
            position += 1
        } else { return false }
        try skipSpace(&position, end: end, phase: .expression)
        if allowFilterTail {
            while position < end && source.bytes[position] == 124 {
                try budget.step(.expression); position += 1
                try skipSpace(&position, end: end, phase: .expression)
                guard position < end, let prefix = try SOFilterNameGrammar.scan(source.bytes[position..<end], charge: {
                    try budget.step(.expression)
                }) else { return false }
                position += prefix.byteCount
                try skipSpace(&position, end: end, phase: .expression)
            }
        }
        return position == end
    }

    private mutating func rejectContextualDirective(_ name: String, parts: TagParts, frame: SOFrameEvent,
                                                    project: Bool, fallback: String) throws -> Never {
        if project, frame.role == .tag, try hasSimpleRejectionMarkup(parts.rest) {
            try budget.step(.validation)
            try Task.checkCancellation()
            let tokenStart = parts.rest.lowerBound - parts.name.utf8.count
            if name == "endifchanged" {
                throw retained(ParserError.unknownTag(name))
            }
            if name == "elsif" {
                throw SPFailure.syntax("Unknown tag '\(name)'", tokenStart)
            }
            throw SPFailure.syntax("Unexpected token: \(name)", tokenStart)
        }
        throw SPFailure.syntax(fallback, frame.complete.lowerBound)
    }

    private mutating func directStatement(_ parts: TagParts, in owner: SOOwnedPayload, frame: SOFrameEvent,
                                          plainUnknownDiagnostic: Bool,
                                          nativeSimpleMarkupDiagnostic: Bool = false) throws -> ASTNode {
        let position = frame.complete.lowerBound
        let lexicalOwner: SODirectLexicalOwner? = frame.role == .tag
            ? .tag(frame, name: parts.name, rest: parts.rest) : nil
        if let custom = extensionProfile.tag(named: parts.name), custom.body == nil {
            try Task.checkCancellation()
            let markup = try customMarkup(custom, rest: parts.rest, opening: position)
            return .customTag(CustomTagNode(definition: custom, markup: markup.text, arguments: markup.arguments,
                                            namedArguments: markup.named, partial: markup.partial,
                                            partialTemplate: markup.partialTemplate,
                                            location: location(position, span: tagSpan(frame.complete))))
        }
        switch parts.name {
        case "assign":
            let header = try owner.child(parts.rest, source: source)
            let (name, rhs) = try directAssignmentTarget(header, innerLiquid: frame.role == .statement)
            return .assign(variable: name, value: try directExpression(header.child(rhs, source: source), assignmentRHS: true,
                                                                       lexicalOwner: lexicalOwner),
                           location: RenderLocation(line: source.line(at: position), suppressErrorText: true,
                                                    hasOriginalSource: frame.role != .statement,
                                                    span: tagSpan(frame.complete)))
        case "echo":
            // Empty echo is an empty string (not an empty output null).
            // Preserve the retained location-free empty echo AST. Nonempty
            // echo keeps its existing expression policy.
            var cursor = parts.rest.lowerBound
            try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
            if cursor == parts.rest.upperBound {
                try budget.step(.expression)
                return .echo(expression: .literal(.string(InlineString(""))))
            }
            return .echo(expression: try directExpression(owner.child(parts.rest, source: source), lexicalOwner: lexicalOwner),
                         location: RenderLocation(line: source.line(at: position),
                                                  suppressErrorText: false, hasOriginalSource: frame.role != .statement,
                                                  span: tagSpan(frame.complete)))
        case "increment", "decrement", "break", "continue", "cycle":
            return try directLeafStatement(parts.name, payload: owner.child(parts.rest, source: source),
                                           span: tagSpan(frame.complete))
        case "include", "render":
            return try directPartialStatement(isRender: parts.name == "render",
                                              payload: owner.child(parts.rest, source: source), opening: position,
                                              span: tagSpan(frame.complete))
        case "empty":
            // The retained for grammar uses else, not an empty tag.
            // This reserved token has no ordinary-statement authority.
            try budget.step(.validation)
            throw SPFailure.syntax("Unexpected token: empty", parts.rest.lowerBound - parts.name.utf8.count)
        default:
            // Known excluded platform tags are still terminal public
            // language errors with lexically simple markup, including
            // named empty parentheses and a quoted file spelling.
            if ["macro", "extends", "debug", "load"].contains(parts.name),
               try hasSimpleRejectionMarkup(parts.rest, platformExclusion: true) {
                try budget.step(.validation)
                try Task.checkCancellation()
                throw retained(ParserError.unknownTag(parts.name))
            }
            // Classify only a top-level, identifier-token tag with empty
            // markup. Reserved tokens, contextual/opaque identities and
            // nonempty or ambiguous markup still require their own policy.
            // In particular, do not shadow the case pre-branch discard
            // semantics or the legacy liquid comment-prefix rewriting.
            if plainUnknownDiagnostic || nativeSimpleMarkupDiagnostic,
               SPExpressionReader.headerKeyword(parts.name) == nil,
               !["#", "doc", "enddoc", "ifchanged", "endifchanged"].contains(parts.name),
               !(frame.role == .statement && parts.name.hasPrefix("comment")) {
                var cursor = parts.rest.lowerBound
                try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
                // The original, standalone liquid statement has no public
                // original markup coordinates. Prove only the same simple
                // unknown-tag suffix as on the ordinary tag route; never
                // parse it as an executable expression.
                let simpleMarkup = nativeSimpleMarkupDiagnostic || (plainUnknownDiagnostic && frame.role == .statement)
                    ? try hasSimpleRejectionMarkup(cursor..<parts.rest.upperBound, allowFilterTail: true) : false
                if cursor == parts.rest.upperBound || simpleMarkup {
                    try budget.step(.validation)
                    try Task.checkCancellation()
                    // Legacy unknownTag has no source coordinate.
                    throw retained(ParserError.unknownTag(parts.name))
                }
            }
            throw SPFailure.unsupported("liquid statement \(parts.name)", position)
        }
    }

    // Composition parses only the owned header. Name selection, dependency
    // resolution, evaluation order, partial preparation and scope belong to
    // the existing runtime. The two tags differ in name and for grammar,
    // not in source ownership or the representation of their bindings.
    private mutating func directPartialStatement(isRender: Bool, payload: SOOwnedPayload, opening: Int,
                                                 span: SourceSpan = .unknown) throws -> ASTNode {
        let renderLocation = location(opening, span: span)
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        let renderNameError = "Syntax error in tag 'render' - Template name must be a quoted string"
        if isRender, try reader.headerPeek() == nil {
            if mode == .strict2 {
                throw SPFailure.syntax("Expected string but found end_of_string", reader.headerOffset)
            }
            throw LiquidError.syntax(message: renderNameError, line: nil, column: nil)
        }
        let referenceStart = reader.headerOffset
        let reference = try reader.headerPartialReference()
        let template: InlineString
        switch reference {
        case .literal(.string(let name)):
            template = name
        default:
            if isRender {
                if mode != .strict2 {
                    throw LiquidError.syntax(message: renderNameError, line: nil, column: nil)
                }
                throw SPFailure.syntax("Expected string literal", referenceStart)
            }
            // Preserve a direct variable's spelling for exact-registry
            // selection. Other evaluated expressions imply no literal name.
            if case .variable(let name) = reference { template = name }
            else { template = InlineString("") }
        }

        var bindings = PartialBindings()
        bindings.reserveCapacity(4)
        var alias: InlineString?
        if mode == .strict2, try reader.headerConsumeWord("as") {
            alias = try reader.headerIdentifier()
        }
        _ = try reader.headerConsume(44)

        while try reader.headerPeek() != nil {
            if try reader.headerConsumeWord("with") {
                bindings.withExpression = try reader.headerOperand().expression
                if try reader.headerConsumeWord("as") { alias = try reader.headerIdentifier() }
            } else if try reader.headerConsumeWord("for") {
                if isRender {
                    bindings.forExpression = try reader.headerOperand().expression
                } else {
                    // Include-for preserves the old full filter expression,
                    // including in strict2; render-for admits a primary only.
                    bindings.forExpression = try reader.headerExpression(allowStrict2Filters: true)
                }
                if try reader.headerConsumeWord("as") { alias = try reader.headerIdentifier() }
            } else if try reader.headerAttributeName() != nil {
                let name = try reader.headerIdentifier()
                guard try reader.headerConsume(58) else {
                    if mode == .strict2, let next = try reader.headerPeek(), next == 44 {
                        throw SPFailure.syntax("Expected colon but found comma", reader.headerOffset)
                    }
                    if mode == .strict2, try reader.headerPeek() == nil {
                        throw SPFailure.syntax("Expected colon but found end_of_string", reader.headerOffset)
                    }
                    try reader.headerUnexpected()
                }
                // PartialBindings retains first insertion order and replaces
                // the value of a repeated name. Do not normalize spellings or
                // invent separate control bindings for _for/_with.
                bindings[name.string] = try reader.headerOperand().expression
            } else {
                try reader.requireHeaderEnd()
                throw SPFailure.invalidOwnership
            }
            _ = try reader.headerConsume(44)
        }
        try reader.requireHeaderEnd()
        try Task.checkCancellation()
        return .include(template: template, reference: reference, with: bindings.isEmpty ? nil : bindings,
                        as: alias, isRender: isRender, location: renderLocation)
    }

    private mutating func directLeafStatement(_ name: String, payload: SOOwnedPayload, span: SourceSpan) throws -> ASTNode {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            extensionProfile: extensionProfile,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        switch name {
        case "increment", "decrement":
            let counter = try reader.headerIdentifier(allowEmpty: mode != .strict2)
            try reader.requireHeaderEnd()
            try Task.checkCancellation()
            return name == "increment" ? .increment(name: counter, span: span) : .decrement(name: counter, span: span)
        case "break", "continue":
            try reader.requireHeaderEnd()
            try Task.checkCancellation()
            return name == "break" ? .break : .continue
        case "cycle":
            guard try reader.headerPeek() != nil else {
                throw SPFailure.syntax("Syntax Error in 'cycle' - Valid syntax: cycle [name :] var [, var2, var3 ...]", reader.headerOffset)
            }
            let first = try reader.headerOperand(cycleDotLookup: true).expression
            var group: LiquidExpression?
            var items: [LiquidExpression] = []
            if try reader.headerConsume(58) {
                group = first
                items.append(try reader.headerOperand(cycleDotLookup: true).expression)
            } else {
                items.append(first)
            }
            while true {
                if mode != .strict2 { try reader.discardCycleFragmentSuffix() }
                guard try reader.headerConsume(44) else { break }
                // The pinned parser permits one terminal comma in all modes.
                if try reader.headerPeek() == nil { break }
                items.append(try reader.headerOperand(cycleDotLookup: true).expression)
            }
            try reader.requireHeaderEnd()
            try Task.checkCancellation()
            return .cycle(group: group, items: items, site: CycleSiteIdentity(span: span))
        default:
            throw SPFailure.invalidOwnership
        }
    }

    private mutating func directInertClosingSuffix(_ payload: SOOwnedPayload) throws {
        let parts = try tagParts(payload.range)
        _ = try payload.child(parts.rest, source: source)
        var position = parts.rest.lowerBound
        try skipSpace(&position, end: parts.rest.upperBound, phase: .validation)
        while position < parts.rest.upperBound {
            let amount = min(256, parts.rest.upperBound - position)
            try budget.step(.validation, by: amount)
            position += amount
        }
    }
}

// MARK: - Application tags (ADR 0004)

extension SODirectAssembly {
    fileprivate static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12 }

    /// The markup text without surrounding whitespace.
    fileprivate func trimmedMarkup(_ range: Range<Int>) -> String {
        var lower = range.lowerBound, upper = range.upperBound
        while lower < upper, Self.isSpace(source.bytes[lower]) { lower += 1 }
        while upper > lower, Self.isSpace(source.bytes[upper - 1]) { upper -= 1 }
        return String(decoding: source.bytes[lower..<upper], as: UTF8.self)
    }

    /// Parses a custom tag's markup with the grammar the tag selected.
    fileprivate mutating func customMarkup(_ definition: LiquidTagDefinition, rest: Range<Int>,
                                           opening: Int) throws -> SODirectCustomMarkup {
        try budget.step(.validation, by: max(1, rest.count))
        var markup = SODirectCustomMarkup(text: trimmedMarkup(rest))
        switch definition.markup {
        case .raw:
            break
        case .none:
            guard markup.text.isEmpty else {
                throw SPFailure.syntax("Tag '\(definition.name)' takes no markup", opening)
            }
        case .arguments:
            guard !markup.text.isEmpty else { break }
            let filter = try syntheticFilter(markup.text, tag: definition.name, opening: opening)
            markup.arguments = filter.arguments
            markup.named = filter.namedArguments.map { (name: $0.name, value: $0.value) }
        case .partialReference:
            try partialReferenceMarkup(&markup, tag: definition.name, opening: opening)
        }
        return markup
    }

    /// Parses `markup` as the arguments of one filter, with the template's mode.
    private func syntheticFilter(_ markup: String, tag: String, opening: Int) throws -> Filter {
        let template = try syntheticTemplate("{{ t | t: " + markup + " }}", tag: tag, opening: opening)
        guard case .template(let nodes) = template.ast, nodes.count == 1,
              case .output(.filtered(.variable(let input), let filters), _) = nodes[0],
              input.string == "t", filters.count == 1, filters[0].name.string == "t" else {
            throw SPFailure.syntax("Invalid markup for tag '\(tag)'", opening)
        }
        return filters[0]
    }

    /// Parses one expression, as it would appear inside `{{ }}`.
    private func syntheticExpression(_ text: String, tag: String, opening: Int) throws -> LiquidExpression {
        let template = try syntheticTemplate("{{ " + text + " }}", tag: tag, opening: opening)
        guard case .template(let nodes) = template.ast, nodes.count == 1, case .output(let expression, _) = nodes[0] else {
            throw SPFailure.syntax("Invalid markup for tag '\(tag)'", opening)
        }
        return expression
    }

    private func syntheticTemplate(_ text: String, tag: String, opening: Int) throws -> LiquidTemplate {
        do {
            return try LiquidTemplate(text, syntaxMode: mode, limits: limits)
        } catch let error as LiquidError where error.code == .syntax {
            throw SPFailure.syntax("Invalid markup for tag '\(tag)': \(error.message)", opening)
        }
    }

    /// A partial reference (bare path, quoted string or `{{ expression }}`), then
    /// `name=value` parameters whose values are quoted strings or expressions.
    private func partialReferenceMarkup(_ markup: inout SODirectCustomMarkup, tag: String, opening: Int) throws {
        let bytes = Array(markup.text.utf8)
        var position = 0
        func fail(_ reason: String) -> SPFailure {
            SPFailure.syntax("Invalid markup for tag '\(tag)': \(reason)", opening)
        }
        func skipSpace() { while position < bytes.count, Self.isSpace(bytes[position]) { position += 1 } }
        func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
        func quoted() throws -> String? {
            guard position < bytes.count, bytes[position] == 34 || bytes[position] == 39 else { return nil }
            let quote = bytes[position]
            let start = position + 1
            guard let end = bytes[start...].firstIndex(of: quote) else { throw fail("unterminated string") }
            position = end + 1
            return text(start..<end)
        }
        guard !bytes.isEmpty else { throw fail("a partial reference is required") }
        if let literal = try quoted() {
            markup.partial = .literal(.string(InlineString(literal)))
        } else {
            // A bare path, possibly with `{{ }}` interpolations such as `{{ name }}.html`.
            let start = position
            var interpolated = false
            while position < bytes.count, !Self.isSpace(bytes[position]) {
                if position + 1 < bytes.count, bytes[position] == 123, bytes[position + 1] == 123 {
                    interpolated = true
                    position += 2
                    while position + 1 < bytes.count, !(bytes[position] == 125 && bytes[position + 1] == 125) { position += 1 }
                    guard position + 1 < bytes.count else { throw fail("unterminated {{") }
                    position += 2
                } else {
                    position += 1
                }
            }
            if interpolated {
                let template = try syntheticTemplate(text(start..<position), tag: tag, opening: opening)
                guard case .template(let nodes) = template.ast, nodes.allSatisfy({ node in
                    switch node { case .text, .output: return true; default: return false }
                }) else { throw fail("only {{ }} interpolation is allowed in a partial reference") }
                markup.partialTemplate = nodes
            } else {
                markup.partial = .literal(.string(InlineString(text(start..<position))))
            }
        }
        while true {
            skipSpace()
            guard position < bytes.count else { break }
            let keyStart = position
            while position < bytes.count, bytes[position] == 45 || bytes[position] == 95 ||
                    (48...57).contains(bytes[position]) || (65...90).contains(bytes[position]) ||
                    (97...122).contains(bytes[position]) { position += 1 }
            guard position > keyStart else { throw fail("expected a parameter name") }
            let key = text(keyStart..<position)
            skipSpace()
            guard position < bytes.count, bytes[position] == 61 else { throw fail("expected '=' after '\(key)'") }
            position += 1
            skipSpace()
            let value: LiquidExpression
            if let literal = try quoted() {
                value = .literal(.string(InlineString(literal)))
            } else {
                let start = position
                while position < bytes.count, !Self.isSpace(bytes[position]) { position += 1 }
                guard position > start else { throw fail("expected a value for '\(key)'") }
                value = try syntheticExpression(text(start..<position), tag: tag, opening: opening)
            }
            guard !markup.named.contains(where: { $0.name == key }) else { throw fail("duplicate parameter '\(key)'") }
            markup.named.append((name: key, value: value))
        }
    }

    /// The tag name of a `{% ... %}` frame, read without parsing its markup.
    fileprivate func plainTagName(_ range: Range<Int>) -> (name: String, restIsEmpty: Bool) {
        var position = range.lowerBound
        while position < range.upperBound, Self.isSpace(source.bytes[position]) { position += 1 }
        let start = position
        while position < range.upperBound, !Self.isSpace(source.bytes[position]) { position += 1 }
        let name = String(decoding: source.bytes[start..<position], as: UTF8.self)
        while position < range.upperBound, Self.isSpace(source.bytes[position]) { position += 1 }
        return (name, position == range.upperBound)
    }
}
