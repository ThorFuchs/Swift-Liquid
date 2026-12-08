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

private enum SODirectDirective {
    case openIf, openUnless, elsif, otherwise, endIf, endUnless, ordinary
    init(_ name: String) {
        switch name {
        case "if": self = .openIf
        case "unless": self = .openUnless
        case "elsif": self = .elsif
        case "else": self = .otherwise
        case "endif": self = .endIf
        case "endunless": self = .endUnless
        default: self = .ordinary
        }
    }
}

private struct SODirectConditionalBlock {
    enum Kind { case conditional, unless }
    let kind: Kind
    let opening: Int
    let liquidParent: Int?
    let condition: LiquidExpression
    var bodyStart: Int
    var lastEnd: Int
    var thenNodes: [ASTNode] = []
    var branches: [(LiquidExpression, [ASTNode])] = []
    var activeCondition: LiquidExpression?
    var activeNodes: [ASTNode] = []
    var elseNodes: [ASTNode]?
    var discarded = false

    mutating func finishBranch() {
        if let condition = activeCondition {
            branches.append((condition, activeNodes))
            activeCondition = nil
            activeNodes = []
        }
    }

    mutating func append(_ node: ASTNode) {
        if discarded { return }
        if elseNodes != nil { elseNodes!.append(node) }
        else if activeCondition != nil { activeNodes.append(node) }
        else { thenNodes.append(node) }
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
        var blocks: [SODirectConditionalBlock] = []
        var sawConditional = false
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
                if blocks.last?.liquidParent == parent {
                    throw SPFailure.syntax("Conditional tag was never closed", blocks.last!.opening)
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
                case .openIf, .openUnless:
                    guard blocks.count + 1 < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
                    try budget.step(.validation)
                    blockCheckpoint?("open", opening)
                    try Task.checkCancellation()
                    blockCheckpoint?("header", opening)
                    try Task.checkCancellation()
                    let value = try directCondition(payload.child(parts.rest, source: source))
                    blocks.append(SODirectConditionalBlock(kind: parts.name == "if" ? .conditional : .unless,
                                                     opening: opening, liquidParent: liquidParent, condition: value,
                                                     bodyStart: frame.complete.upperBound, lastEnd: frame.complete.upperBound))
                    sawConditional = true
                case .elsif, .otherwise:
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent else {
                        throw SPFailure.syntax("Unexpected branch directive", opening)
                    }
                    try budget.step(.validation)
                    blockCheckpoint?("branch", opening)
                    try Task.checkCancellation()
                    blocks[last].bodyStart = frame.complete.upperBound
                    if parts.name == "else" {
                        if blocks[last].elseNodes != nil || blocks[last].discarded { blocks[last].discarded = true }
                        else { blocks[last].finishBranch(); blocks[last].elseNodes = [] }
                    } else if blocks[last].elseNodes != nil || blocks[last].discarded {
                        // Parse the owned header for errors but never append its
                        // condition or body to the executable branch tree.
                        _ = try directCondition(payload.child(parts.rest, source: source))
                        blocks[last].discarded = true
                    } else {
                        blocks[last].finishBranch()
                        blocks[last].activeCondition = try directCondition(payload.child(parts.rest, source: source))
                    }
                case .endIf, .endUnless:
                    guard let last = blocks.indices.last, blocks[last].liquidParent == liquidParent else {
                        throw SPFailure.syntax("Unexpected closing directive", opening)
                    }
                    let expected = blocks[last].kind == .conditional ? "endif" : "endunless"
                    guard parts.name == expected else { throw SPFailure.syntax("Mismatched closing directive", opening) }
                    // The matching close has already been established in the
                    // current owned frame. Its remaining bytes are inert data,
                    // not an expression or a source of further directives.
                    try directInertClosingSuffix(payload)
                    try budget.step(.validation)
                    blockCheckpoint?("close", opening)
                    try Task.checkCancellation()
                    blocks[last].finishBranch()
                    let block = blocks.removeLast()
                    if let enclosing = blocks.indices.last, blocks[enclosing].liquidParent == liquidParent {
                        blocks[enclosing].lastEnd = frame.complete.upperBound
                    }
                    let node: ASTNode
                    if block.kind == .unless && block.branches.isEmpty {
                        node = .unless(condition: block.condition, then: block.thenNodes, else: block.elseNodes,
                                       location: location(block.opening, suppressErrorText: mode != .strict2))
                    } else {
                        let initial: LiquidExpression = block.kind == .unless ? .unary(op: .not, expr: block.condition) : block.condition
                        node = .if(condition: initial, then: block.thenNodes, elsif: block.branches, else: block.elseNodes,
                                   location: location(block.opening, suppressErrorText: mode != .strict2))
                    }
                    try append(node)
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
            if blocks.last?.liquidParent == parent {
                throw SPFailure.syntax("Conditional tag was never closed", blocks.last!.opening)
            }
            liquidParent = nil
            try append(.liquid(body: statements))
        }
        if let block = blocks.last {
            throw SPFailure.syntax("Conditional tag was never closed", block.opening)
        }
        let ast = ASTNode.template(nodes)
        if sawConditional || !recoveries.isEmpty { try validateRecoveryASTWork(ast) }
        if sawConditional { blockCheckpoint?("final-validation", source.bytes.count); try Task.checkCancellation() }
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
