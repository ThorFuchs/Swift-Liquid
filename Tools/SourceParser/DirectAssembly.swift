// SPDX-License-Identifier: Apache-2.0
// Isolated direct-assembly experiment. Not linked by the production package.

struct SODirectResult {
    let template: LiquidTemplate
    let tape: SOFrameTape
    let work: [Int]
    let recoveries: [SPRecovery]
}

extension LiquidTemplate {
    fileprivate init(spDirectAST: ASTNode, original: String, mode: LiquidSyntaxMode) {
        self.ast = spDirectAST
        self.source = original
        self.syntaxMode = mode
        self.extensionProfile = .standard
    }
}

private enum SODirectBlockKind: String {
    case conditional = "if"
    case unless
    case capture
    case ifchanged

    var unclosedMessage: String {
        switch self {
        case .conditional, .unless: return "Conditional tag was never closed"
        case .capture, .ifchanged: return "'\(rawValue)' tag was never closed"
        }
    }
}

private enum SODirectDirective {
    case open(SODirectBlockKind), elsif, otherwise, close(SODirectBlockKind), ordinary

    init(_ name: String) {
        switch name {
        case "if": self = .open(.conditional)
        case "unless": self = .open(.unless)
        case "capture": self = .open(.capture)
        case "ifchanged": self = .open(.ifchanged)
        case "elsif": self = .elsif
        case "else": self = .otherwise
        case "endif": self = .close(.conditional)
        case "endunless": self = .close(.unless)
        case "endcapture": self = .close(.capture)
        case "endifchanged": self = .close(.ifchanged)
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
    var branches: [(LiquidExpression, [ASTNode])] = []
    var activeCondition: LiquidExpression?
    var activeNodes: [ASTNode] = []
    var elseNodes: [ASTNode]?
    var discarded = false

    init(kind: Kind, condition: LiquidExpression) {
        self.kind = kind
        self.condition = condition
    }

    func finishBranch() {
        if let condition = activeCondition {
            branches.append((condition, activeNodes))
            activeCondition = nil
            activeNodes = []
        }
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
    }

    let content: Content
    let opening: Int
    let liquidParent: Int?
    var bodyStart: Int
    var lastEnd: Int
    var body: [ASTNode] = []

    var kind: SODirectBlockKind {
        switch content {
        case .conditional(let state): return state.kind == .conditional ? .conditional : .unless
        case .capture: return .capture
        case .ifchanged: return .ifchanged
        }
    }

    mutating func append(_ node: ASTNode) {
        if case .conditional(let state) = content {
            if state.discarded { return }
            if state.elseNodes != nil { state.elseNodes!.append(node); return }
            if state.activeCondition != nil { state.activeNodes.append(node); return }
        }
        body.append(node)
    }

    func completed(location: RenderLocation) -> ASTNode {
        switch content {
        case .conditional(let state):
            state.finishBranch()
            if state.kind == .unless && state.branches.isEmpty {
                return .unless(condition: state.condition, then: body, else: state.elseNodes, location: location)
            }
            let initial: LiquidExpression = state.kind == .unless ? .unary(op: .not, expr: state.condition) : state.condition
            return .if(condition: initial, then: body, elsif: state.branches, else: state.elseNodes, location: location)
        case .capture(let name): return .capture(variable: name, body: body)
        case .ifchanged: return .ifchanged(body)
        }
    }
}


// Own the scanner's tape and budget together so a fresh budget cannot be
// substituted between the S1 text slice and S2 assembly. Consumption forbids
// reusing this invocation; neither type is a public runtime interface.
struct SOFusedInvocation: ~Copyable {
    private let tape: SOFrameTape
    private let limits: LiquidLimits
    private let budget: SPBudget

    init(text: String, name: String, limits: LiquidLimits, workCeiling: Int? = nil,
         checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws {
        try limits.validate()
        try Task.checkCancellation()
        var budget = SPBudget(bytes: text.utf8.count, ceiling: workCeiling, checkpoint: checkpoint)
        tape = try SOFrameTape.fusedTextOnly(text: text, name: name, limits: limits, budget: &budget)
        self.limits = limits
        self.budget = budget
    }

    consuming func finish(mode: LiquidSyntaxMode) throws -> SODirectResult {
        var parser = try SPParser(sealedTape: tape, mode: mode, limits: limits, budget: budget)
        return try parser.parseDirect(tape: tape)
    }
}

// Native S1/S2 path: the legacy framing adapter is never invoked.
struct SONativeInvocation: ~Copyable {
    private let tape: SOFrameTape
    private let limits: LiquidLimits
    private let budget: SPBudget

    init(text: String, name: String, limits: LiquidLimits, workCeiling: Int? = nil,
         checkpoint: (@Sendable (SPPhase, Int) -> Void)? = nil) throws {
        try limits.validate()
        try Task.checkCancellation()
        let admission = try SONativeSourceAdmission.admit(text, limit: limits.sourceBytes)
        var budget = SPBudget(bytes: admission.byteCount, ceiling: workCeiling, checkpoint: checkpoint)
        tape = try SOFrameTape.nativeFraming(admission: admission, name: name, limits: limits, budget: &budget)
        self.limits = limits
        self.budget = budget
    }

    consuming func finish(mode: LiquidSyntaxMode) throws -> SODirectResult {
        var parser = try SPParser(sealedTape: tape, mode: mode, limits: limits, budget: budget)
        return try parser.parseDirect(tape: tape)
    }
}

extension SPParser {
    // The budget is the invocation-owned budget returned by source admission
    // and framing. This initializer remains internal to the experiment.
    fileprivate init(sealedTape: SOFrameTape, mode: LiquidSyntaxMode, limits: LiquidLimits, budget: SPBudget) throws {
        try limits.validate()
        try Task.checkCancellation()
        let source = sealedTape.sourceBuffer
        guard source.bytes.count <= limits.sourceBytes else { throw LiquidError.limitExceeded("sourceBytes") }
        self.source = source
        self.mode = mode
        self.limits = limits
        self.budget = budget
        afterCompletion = nil
        conditionCheckpoint = nil
        recoveryCheckpoint = nil
        blockCheckpoint = nil
    }

    fileprivate mutating func parseDirect(tape: SOFrameTape) throws -> SODirectResult {
        do { return try assembleDirect(tape) }
        catch SPFailure.syntax(let message, let offset) {
            throw LiquidError.syntax(message: message, line: source.line(at: offset), column: source.column(at: offset))
        }
    }

    mutating func parseDirect() throws -> SODirectResult {
        do { return try projectDirect() }
        catch SPFailure.syntax(let message, let offset) {
            throw LiquidError.syntax(message: message, line: source.line(at: offset), column: source.column(at: offset))
        }
    }

    private mutating func projectDirect() throws -> SODirectResult {
        recoveries.removeAll(keepingCapacity: true)
        let tape = try SOFrameTape.experimentalFraming(source: source, maxDepth: limits.nestingDepth, budget: &budget)
        return try assembleDirect(tape)
    }

    private mutating func assembleDirect(_ tape: SOFrameTape) throws -> SODirectResult {
        guard source.identity === tape.sourceBuffer.identity else { throw SPFailure.invalidOwnership }
        recoveries.removeAll(keepingCapacity: true)
        var nodes: [ASTNode] = []
        var statements: [ASTNode] = []
        var liquidParent: Int?
        var blocks: [SODirectBlock] = []
        var sawBlock = false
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
            if let parent = liquidParent, frame.parent != parent {
                if let block = blocks.last, block.liquidParent == parent {
                    throw SPFailure.syntax(block.kind.unclosedMessage, block.opening)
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
                try append(.text(source.value(try tape.effectiveText(part: part, source: source)?.range ?? body)))
            case .raw:
                try append(.raw(source.value(try tape.effectiveText(part: part, source: source)?.range ?? body)))
            case .opaque:
                if liquidParent == nil { try append(.comment) }
            case .output:
                let payload = try tape.ownedPayload(frame: part.frame, source: source)
                try append(.output(try directExpression(payload, allowEmpty: true), location: location(opening)))
            case .tag, .statement:
                let payload = try tape.ownedPayload(frame: part.frame, source: source)
                let parts = try tagParts(payload.range)
                switch SODirectDirective(parts.name) {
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
                    }
                    blocks.append(SODirectBlock(content: content, opening: opening, liquidParent: liquidParent,
                                                bodyStart: frame.complete.upperBound, lastEnd: frame.complete.upperBound))
                    sawBlock = true
                case .elsif, .otherwise:
                    // Branches are admitted by the current owner, never by
                    // searching outward for an otherwise compatible block.
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent,
                          case .conditional(let state) = blocks[last].content else {
                        throw SPFailure.syntax("Unexpected branch directive", opening)
                    }
                    try budget.step(.validation)
                    blockCheckpoint?("branch", opening)
                    try Task.checkCancellation()
                    blocks[last].bodyStart = frame.complete.upperBound
                    if parts.name == "else" {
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
                    }
                case .close(let kind):
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent else {
                        throw SPFailure.syntax("Unexpected closing directive", opening)
                    }
                    guard blocks[last].kind == kind else { throw SPFailure.syntax("Mismatched closing directive", opening) }
                    switch kind {
                    case .conditional, .unless:
                        // Preserve the existing reviewed conditional closing
                        // suffix policy; do not broaden it to other families.
                        try directInertClosingSuffix(payload)
                    case .capture, .ifchanged:
                        try directHeaderEnd(payload.child(parts.rest, source: source))
                    }
                    try budget.step(.validation)
                    blockCheckpoint?("close", opening)
                    try Task.checkCancellation()
                    let block = blocks.removeLast()
                    if let enclosing = blocks.indices.last, blocks[enclosing].liquidParent == liquidParent {
                        blocks[enclosing].lastEnd = frame.complete.upperBound
                    }
                    try append(block.completed(location: location(block.opening, suppressErrorText: mode != .strict2)))
                case .ordinary:
                    try append(directStatement(parts, in: payload, at: opening))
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
                throw SPFailure.syntax(block.kind.unclosedMessage, block.opening)
            }
            liquidParent = nil
            try append(.liquid(body: statements))
        }
        if let block = blocks.last {
            throw SPFailure.syntax(block.kind.unclosedMessage, block.opening)
        }
        let ast = ASTNode.template(nodes)
        if sawBlock || !recoveries.isEmpty { try validateRecoveryASTWork(ast) }
        if sawBlock { blockCheckpoint?("final-validation", source.bytes.count); try Task.checkCancellation() }
        try validateTemplate(ast, limits: limits)
        try budget.step(.completion)
        afterCompletion?()
        return SODirectResult(template: LiquidTemplate(spDirectAST: ast, original: source.text, mode: mode),
                              tape: tape, work: budget.work, recoveries: recoveries)
    }


    private mutating func directExpression(_ payload: SOOwnedPayload, allowEmpty: Bool = false) throws -> LiquidExpression {
        var expression = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                                depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = expression.budget }
        switch try expression.expression(allowEmpty: allowEmpty, checkpoint: recoveryCheckpoint) {
        case .success(let value): return value
        case .recovered(let value, let recovery):
            guard recovery.span.start.identity === source.identity,
                  payload.range.lowerBound <= recovery.span.range.lowerBound,
                  recovery.span.range.upperBound <= payload.range.upperBound else { throw SPFailure.invalidOwnership }
            recoveries.append(recovery)
            return value
        case .rejected(let failure): throw failure
        }
    }

    private mutating func directCondition(_ payload: SOOwnedPayload) throws -> LiquidExpression {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            depthLimit: limits.nestingDepth, budget: budget)
        let value: LiquidExpression
        do { value = try reader.condition(checkpoint: conditionCheckpoint); budget = reader.budget }
        catch { budget = reader.budget; throw error }
        try validateConditionWork(value)
        return value
    }

    private mutating func directCaptureTarget(_ payload: SOOwnedPayload) throws -> InlineString {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        let name = try reader.headerCaptureTarget()
        try reader.requireHeaderEnd()
        return name
    }

    private mutating func directHeaderEnd(_ payload: SOOwnedPayload) throws {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        try reader.requireHeaderEnd()
    }

    private mutating func directStatement(_ parts: TagParts, in owner: SOOwnedPayload, at position: Int) throws -> ASTNode {
        switch parts.name {
        case "assign":
            var cursor = parts.rest.lowerBound
            try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
            let name = try identifier(&cursor, end: parts.rest.upperBound)
            try skipSpace(&cursor, end: parts.rest.upperBound, phase: .expression)
            guard cursor < parts.rest.upperBound, source.bytes[cursor] == 61 else {
                throw SPFailure.syntax("Expected assignment '='", cursor)
            }
            try budget.step(.expression)
            return .assign(variable: name, value: try directExpression(owner.child((cursor + 1)..<parts.rest.upperBound, source: source)),
                           location: location(position, suppressErrorText: mode != .strict2))
        case "echo":
            return .echo(expression: try directExpression(owner.child(parts.rest, source: source)), location: location(position))
        case "increment", "decrement", "break", "continue", "cycle":
            return try directLeafStatement(parts.name, payload: owner.child(parts.rest, source: source))
        default: throw SPFailure.unsupported("liquid statement \(parts.name)", position)
        }
    }

    private mutating func directLeafStatement(_ name: String, payload: SOOwnedPayload) throws -> ASTNode {
        var reader = try SOExpressionReader(source: source, payload: payload, mode: mode,
                                            depthLimit: limits.nestingDepth, budget: budget)
        defer { budget = reader.budget }
        switch name {
        case "increment", "decrement":
            let counter = try reader.headerIdentifier(allowEmpty: mode != .strict2)
            try reader.requireHeaderEnd()
            try Task.checkCancellation()
            return name == "increment" ? .increment(name: counter) : .decrement(name: counter)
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
            return .cycle(group: group, items: items, site: CycleSiteIdentity())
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
