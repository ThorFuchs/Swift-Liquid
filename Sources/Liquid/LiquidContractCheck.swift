// SPDX-License-Identifier: Apache-2.0
import JSON
import JSONSchema

/// What the host contributes to a contract check.
public struct LiquidContractEnvironment: Sendable {
    /// JSON Schemas (Draft 2020-12) for named parameter types, such as `post`.
    /// A named type without an entry is reported once and its fields are not checked.
    public var namedTypes: [String: JSON]
    /// Inputs every template may read without declaring them, such as `site` or `page`.
    public var globals: Set<String>
    /// Partial sources by name, used to check `render` calls against the partial's contract.
    public var partials: [String: String]
    /// Reports warnings as errors.
    public var strict: Bool

    /// Creates a check environment.
    /// - Parameters:
    ///   - namedTypes: JSON Schemas for named parameter types.
    ///   - globals: Inputs readable without a declaration.
    ///   - partials: Partial sources by name.
    ///   - strict: Whether warnings count as errors.
    public init(namedTypes: [String: JSON] = [:], globals: Set<String> = [],
                partials: [String: String] = [:], strict: Bool = false) {
        self.namedTypes = namedTypes; self.globals = globals; self.partials = partials; self.strict = strict
    }
}

/// One problem found by a contract check.
public struct LiquidContractFinding: Sendable, Equatable {
    /// A stable rule identifier. New rules may be added in any minor release.
    public struct Rule: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
        /// The identifier, such as `contract.missing_argument`.
        public let rawValue: String
        /// Creates a rule from its identifier.
        /// - Parameter rawValue: The identifier.
        public init(rawValue: String) { self.rawValue = rawValue }
        /// The identifier.
        public var description: String { rawValue }

        /// An `@param` or `@slot` line that cannot be read.
        public static let malformedParameter = Rule(rawValue: "contract.malformed_parameter")
        /// A parameter or slot declared twice.
        public static let duplicateParameter = Rule(rawValue: "contract.duplicate_parameter")
        /// A type that is malformed or names no known schema.
        public static let invalidType = Rule(rawValue: "contract.invalid_type")
        /// A default value that does not match the declared type.
        public static let invalidDefault = Rule(rawValue: "contract.invalid_default")
        /// A second `doc` block, which declares nothing.
        public static let duplicateDoc = Rule(rawValue: "contract.duplicate_doc")
        /// A declared parameter the template never reads.
        public static let unusedParameter = Rule(rawValue: "contract.unused_parameter")
        /// A `render` call without a required argument.
        public static let missingArgument = Rule(rawValue: "contract.missing_argument")
        /// A `render` argument the partial does not declare.
        public static let unrecognizedArgument = Rule(rawValue: "contract.unrecognized_argument")
        /// A `render` argument whose value does not match the declared type.
        public static let argumentType = Rule(rawValue: "contract.argument_type")
        /// A `render` argument passed twice.
        public static let duplicateArgument = Rule(rawValue: "contract.duplicate_argument")
        /// A read of an input that is neither declared nor global.
        public static let undeclaredInput = Rule(rawValue: "contract.undeclared_input")
        /// A field the parameter's schema does not have.
        public static let unknownField = Rule(rawValue: "contract.unknown_field")
        /// A use that does not fit the declared type, such as a loop over a string.
        public static let typeMisuse = Rule(rawValue: "contract.type_misuse")
        /// A `layout` or `embed` call fills a block that the called template does not declare with `@slot`.
        public static let unknownSlot = Rule(rawValue: "contract.unknown_slot")
        /// A `part` tag names a part that the template's `@part` lines do not declare.
        public static let undeclaredPart = Rule(rawValue: "contract.undeclared_part")
        /// A declared `@part` that the template never produces.
        public static let unusedPart = Rule(rawValue: "contract.unused_part")
    }

    /// How serious a finding is.
    public enum Severity: String, Sendable, Hashable {
        /// The template breaks its own or a partial's contract.
        case error
        /// Probably a mistake; an error in strict checks.
        case warning
    }

    /// The rule that produced the finding.
    public let rule: Rule
    /// How serious the finding is.
    public let severity: Severity
    /// A sentence describing the problem.
    public let message: String
    /// Where the problem is; nil when it could not be located.
    public let range: LiquidSourceRange?

    /// Creates a finding.
    /// - Parameters:
    ///   - rule: The rule.
    ///   - severity: How serious the finding is.
    ///   - message: A sentence describing the problem.
    ///   - range: Where the problem is.
    public init(rule: Rule, severity: Severity, message: String, range: LiquidSourceRange?) {
        self.rule = rule; self.severity = severity; self.message = message; self.range = range
    }
}

extension LiquidContractFinding.Rule {
    /// The report code of this rule, or nil for a rule without one.
    ///
    /// Every rule Liquid defines has a code; a rule created from another
    /// identifier has none.
    public var diagnosticCode: LiquidDiagnosticCode? {
        switch self {
        case .malformedParameter: .contractMalformedParameter
        case .duplicateParameter: .contractDuplicateParameter
        case .invalidType: .contractInvalidType
        case .invalidDefault: .contractInvalidDefault
        case .duplicateDoc: .contractDuplicateDoc
        case .unusedParameter: .contractUnusedParameter
        case .missingArgument: .contractMissingArgument
        case .unrecognizedArgument: .contractUnrecognizedArgument
        case .argumentType: .contractArgumentType
        case .duplicateArgument: .contractDuplicateArgument
        case .undeclaredInput: .contractUndeclaredInput
        case .unknownField: .contractUnknownField
        case .typeMisuse: .contractTypeMisuse
        case .unknownSlot: .contractUnknownSlot
        case .undeclaredPart: .contractUndeclaredPart
        case .unusedPart: .contractUnusedPart
        default: nil
        }
    }
}

extension LiquidContractFinding {
    /// The finding as a report issue in the ``LiquidOperationPhase/inspection``
    /// phase, so contract findings and report diagnostics can be shown together.
    ///
    /// The issue's source is the finding's range as an exact extent in the
    /// template the check read; line and column are not set. The issue has no
    /// severity: read ``severity`` from the finding. Nil when the rule has no
    /// ``Rule/diagnosticCode``.
    public var issue: LiquidIssue? {
        guard let code = rule.diagnosticCode else { return nil }
        let source = range.map {
            LiquidSourceLocation(sourceID: $0.template, extent: .exact(startUTF8: $0.utf8.lowerBound, endUTF8: $0.utf8.upperBound),
                                 line: nil, column: nil)
        }
        return LiquidIssue(code: code, phase: .inspection, message: message, source: source, resource: nil)
    }
}

extension LiquidEngine {
    /// Checks a template against its own contract and its `render` calls against
    /// the contracts of the partials they name.
    ///
    /// The check is syntactic, like ``inspectFieldReads(_:)``: it never renders and
    /// reads only the sources in the environment. Reads through dynamic keys,
    /// `include` calls and partials with computed names are skipped, never guessed.
    /// A template without a `doc` block is checked only as a caller.
    /// - Parameters:
    ///   - template: A parsed template.
    ///   - environment: Schemas, globals and partial sources.
    /// - Returns: Findings in source order.
    public func checkContract(_ template: LiquidTemplate,
                              in environment: LiquidContractEnvironment = .init()) throws -> [LiquidContractFinding] {
        let reads = try inspectFieldReads(template)
        let contract = ContractReader.read(template.source, sourceID: .root)
        var checker = ContractChecker(contract: contract, reads: reads, environment: environment, source: Array(template.source.utf8))
        checker.partTags = try ContractChecker.partTags(in: template.ast, limits: limits)
        try checker.run()
        return checker.findings
            .map { environment.strict && $0.severity == .warning
                ? LiquidContractFinding(rule: $0.rule, severity: .error, message: $0.message, range: $0.range) : $0 }
            .enumerated()
            .sorted { ($0.element.range?.utf8.lowerBound ?? .max, $0.offset) < ($1.element.range?.utf8.lowerBound ?? .max, $1.offset) }
            .map(\.element)
    }
}

// MARK: - Checking

internal struct ContractChecker {
    let contract: LiquidTemplateContract?
    let inspection: LiquidFieldReadInspection
    let environment: LiquidContractEnvironment
    let source: [UInt8]
    private(set) var findings: [LiquidContractFinding] = []
    private var partialContracts: [String: LiquidTemplateContract?] = [:]
    private var reportedTypes: Set<String> = []
    /// Named-type schemas compiled once per check by Swift-JSON's JSON Schema compiler.
    private let compiled: [String: CompiledJSONSchema]
    private let invalidSchemas: Set<String>
    /// `part` tags of the template: literal names with their tag bytes, and
    /// whether any name is computed.
    var partTags: (literal: [(name: String, range: Range<Int>?)], dynamic: Bool) = ([], false)

    init(contract: LiquidTemplateContract?, reads: LiquidFieldReadInspection, environment: LiquidContractEnvironment,
         source: [UInt8]) {
        self.contract = contract; self.inspection = reads; self.environment = environment; self.source = source
        var compiled: [String: CompiledJSONSchema] = [:], invalid: Set<String> = []
        for (name, schema) in environment.namedTypes {
            if let schema = try? JSONSchemaCompiler().compileRaw(schema) { compiled[name] = schema } else { invalid.insert(name) }
        }
        self.compiled = compiled; self.invalidSchemas = invalid
    }

    /// Whether a value is valid against the named type's schema; nil when there is none.
    private func validate(_ value: LiquidValue, against type: LiquidContractType) -> Bool? {
        guard case .named(let name) = type, let schema = compiled[name], let json = try? JSON(value),
              let result = try? schema.validate(json) else { return nil }
        return result.isValid
    }

    /// Argument names spelled more than once in a call tag. The parser keeps only
    /// the last value of a repeated name, so the spelling is read from the source.
    private func repeatedNames(in range: LiquidSourceRange?) -> [String] {
        guard let range, range.utf8.upperBound <= source.count else { return [] }
        var counts: [String: Int] = [:], order: [String] = []
        var index = range.utf8.lowerBound
        let end = range.utf8.upperBound
        while index < end {
            let byte = source[index]
            if byte == 34 || byte == 39 {
                index += 1
                while index < end, source[index] != byte { index += 1 }
                index += 1
                continue
            }
            guard ContractReader.isIdentifier(byte) || byte == 45, index == range.utf8.lowerBound
                    || !(ContractReader.isIdentifier(source[index - 1]) || source[index - 1] == 45) else { index += 1; continue }
            var nameEnd = index
            while nameEnd < end, ContractReader.isIdentifier(source[nameEnd]) || source[nameEnd] == 45 || source[nameEnd] == 63 { nameEnd += 1 }
            var cursor = nameEnd
            while cursor < end, source[cursor] == 32 || source[cursor] == 9 { cursor += 1 }
            if cursor < end, source[cursor] == 58 {
                let name = String(decoding: source[index..<nameEnd], as: UTF8.self)
                if counts[name, default: 0] == 1 { order.append(name) }
                counts[name, default: 0] += 1
            }
            index = nameEnd
        }
        return order
    }

    private mutating func report(_ rule: LiquidContractFinding.Rule, _ severity: LiquidContractFinding.Severity,
                                 _ message: String, _ range: LiquidSourceRange?) {
        findings.append(.init(rule: rule, severity: severity, message: message, range: range))
    }

    mutating func run() throws {
        if let contract {
            findings += contract.problems
            for parameter in contract.parameters {
                checkNamedTypes(parameter.type, at: parameter.range)
                if let value = parameter.defaultValue, let type = parameter.type, validate(value, against: type) == false {
                    report(.invalidDefault, .error, "The default of '\(parameter.name)' is not valid for schema '\(type)'.", parameter.range)
                }
            }
            try checkReads(contract)
            checkParts(contract)
        }
        try checkCalls()
        try checkLayoutCalls()
    }

    // MARK: Parts

    static func partTags(in ast: ASTNode, limits: LiquidLimits) throws
        -> (literal: [(name: String, range: Range<Int>?)], dynamic: Bool) {
        var literal: [(name: String, range: Range<Int>?)] = [], dynamic = false
        var stack = [(ast, 0)]
        while let (node, depth) = stack.popLast() {
            try Task.checkCancellation()
            guard depth < limits.nestingDepth else { throw LiquidError.limitExceeded("nestingDepth") }
            if case .customTag(let tag) = node, tag.definition.builtin == .part, let name = tag.arguments.first {
                if case .literal(.string(let value)) = name { literal.append((value.string, tag.location?.span.range)) }
                else { dynamic = true }
            }
            for child in node.children.reversed() { stack.append((child, depth + 1)) }
        }
        return (literal, dynamic)
    }

    /// Checked only when the contract declares parts. A declared part counts as
    /// unused only when the template could not produce it elsewhere: no computed
    /// part names and no partial, layout or embed calls.
    private mutating func checkParts(_ contract: LiquidTemplateContract) {
        guard !contract.parts.isEmpty else { return }
        let declared = Set(contract.parts.map(\.name))
        var reported: Set<String> = []
        for tag in partTags.literal where !declared.contains(tag.name) && reported.insert(tag.name).inserted {
            report(.undeclaredPart, .warning, "Part '\(tag.name)' is not declared with @part.",
                   tag.range.map { LiquidSourceRange(template: .root, utf8: $0) })
        }
        guard !partTags.dynamic, inspection.partialCalls.isEmpty else { return }
        let produced = Set(partTags.literal.map(\.name))
        for part in contract.parts where !produced.contains(part.name) {
            report(.unusedPart, .warning, "Part '\(part.name)' is declared but never produced.", part.range)
        }
    }

    // MARK: Types

    private mutating func checkNamedTypes(_ type: LiquidContractType?, at range: LiquidSourceRange?) {
        guard let type else { return }
        switch type {
        case .array(let element): checkNamedTypes(element, at: range)
        case .named(let name) where compiled[name] == nil && !reportedTypes.contains(name):
            reportedTypes.insert(name)
            if invalidSchemas.contains(name) {
                report(.invalidType, .error, "The schema for type '\(name)' is not a valid JSON Schema.", range)
            } else {
                report(.invalidType, .warning, "Type '\(name)' has no schema; its fields are not checked.", range)
            }
        default: break
        }
    }

    private func shape(of type: LiquidContractType?) -> ContractShape {
        guard let type else { return .any }
        switch type {
        case .string: return .kinds([.string])
        case .number: return .kinds([.number])
        case .boolean: return .kinds([.boolean])
        case .object: return .kinds([.object])
        case .array(let element): return .array(shape(of: element))
        case .named(let name):
            guard let schema = compiled[name], let root = SchemaNode(schema) else { return .any }
            return .schema(root, name: name)
        }
    }

    /// The shape of the value a read starts from, before its steps.
    private func rootShape(_ read: LiquidFieldRead, depth: Int = 0) -> ContractShape {
        guard depth < 16 else { return .any }
        switch read.binding {
        case .input:
            return contract?.parameter(named: read.path.root).map { shape(of: $0.type) } ?? .any
        case .loopVariable(let index):
            let binding = inspection.bindings[index]
            guard binding.filters.isEmpty, let source = binding.valueRead else { return .any }
            return shape(of: inspection.reads[source], depth: depth + 1).element
        case .local(let indices) where indices.count == 1:
            let binding = inspection.bindings[indices[0]]
            guard binding.kind == .assign, binding.filters.isEmpty, let source = binding.valueRead else { return .any }
            return shape(of: inspection.reads[source], depth: depth + 1)
        default:
            return .any
        }
    }

    private func shape(of read: LiquidFieldRead, depth: Int = 0) -> ContractShape {
        var current = rootShape(read, depth: depth)
        for step in read.path.steps {
            switch current.step(step) {
            case .found(let next): current = next
            case .missing, .misuse: return .any
            }
        }
        return current
    }

    // MARK: Reads

    private mutating func checkReads(_ contract: LiquidTemplateContract) throws {
        var used: Set<String> = []
        var undeclared: Set<String> = []
        let declared = Set(contract.parameters.map(\.name))
        for read in inspection.reads {
            try Task.checkCancellation()
            switch read.binding {
            case .input, .maybeLocal:
                used.insert(read.path.root)
                if !declared.contains(read.path.root), !environment.globals.contains(read.path.root),
                   undeclared.insert(read.path.root).inserted {
                    report(.undeclaredInput, .warning,
                           "'\(read.path.root)' is read but neither declared with @param nor global.", read.rootRange ?? read.range)
                }
            default: break
            }
            checkSteps(of: read)
        }
        // A shared-scope include may read any parameter.
        guard !inspection.partialCalls.contains(where: { $0.kind == .include }) else { return }
        for parameter in contract.parameters where !used.contains(parameter.name) {
            report(.unusedParameter, .warning, "Parameter '\(parameter.name)' is never read.", parameter.range)
        }
    }

    private mutating func checkSteps(of read: LiquidFieldRead) {
        var current = rootShape(read)
        var walked = LiquidFieldPath(read.path.root)
        for step in read.path.steps {
            switch current.step(step) {
            case .found(let next):
                current = next
                walked = walked.appending(step)
            case .missing(let closed, let typeName):
                let owner = typeName.map { "schema '\($0)'" } ?? "its schema"
                if case .key(let key) = step {
                    report(.unknownField, closed ? .error : .warning,
                           "'\(walked)' has no field '\(key)' in \(owner).", read.range)
                }
                return
            case .misuse(let kind):
                report(.typeMisuse, .warning, "'\(walked)' is a \(kind) and has no field '\(step.spelling)'.", read.range)
                return
            }
        }
        if read.role == .loopCollection, case .kinds(let kinds) = current, !kinds.isEmpty,
           kinds.isDisjoint(with: [.array, .object, .null]) {
            report(.typeMisuse, .warning, "'\(read.path)' is a \(kinds.sorted()[0]) and cannot be iterated.", read.range)
        }
    }

    // MARK: Calls

    private mutating func calleeContract(_ name: String) -> LiquidTemplateContract? {
        if let cached = partialContracts[name] { return cached }
        let contract = environment.partials[name].flatMap { ContractReader.read($0, sourceID: .partial(name)) }
        partialContracts[name] = contract
        return contract
    }

    private mutating func checkCalls() throws {
        for call in inspection.partialCalls where call.kind == .render {
            try Task.checkCancellation()
            guard case .literal(let name) = call.name, let callee = calleeContract(name) else { continue }
            var passed: [(argument: LiquidPartialArgument, each: Bool)] = call.arguments.map { ($0, false) }
            if let with = call.with { passed.append((with, false)) }
            if let each = call.for { passed.append((each, true)) }
            let seen = checkArguments(passed, to: name, contract: callee, range: call.range)
            reportMissing(callee, of: name, seen: seen, range: call.range)
        }
    }

    /// `embed` is isolated like `render`; a layout also sees the page's
    /// variables, so its required parameters may come from there and are not
    /// reported as missing.
    private mutating func checkLayoutCalls() throws {
        for call in inspection.partialCalls where call.kind == .layout || call.kind == .embed {
            try Task.checkCancellation()
            guard case .literal(let name) = call.name, let callee = calleeContract(name) else { continue }
            let seen = checkArguments(call.arguments.map { ($0, false) }, to: name, contract: callee, range: call.range)
            if call.kind == .embed { reportMissing(callee, of: name, seen: seen, range: call.range) }
            guard !callee.slots.isEmpty else { continue }
            for slot in call.filledSlots where !callee.slots.contains(where: { $0.name == slot }) {
                report(.unknownSlot, .warning, "'\(name)' declares no slot '\(slot)'.", call.range)
            }
        }
    }

    private mutating func reportMissing(_ callee: LiquidTemplateContract, of name: String, seen: Set<String>,
                                        range: LiquidSourceRange?) {
        for parameter in callee.parameters where parameter.isRequired && !seen.contains(parameter.name) {
            report(.missingArgument, .error, "'\(name)' requires the argument '\(parameter.name)'.", range)
        }
    }

    /// Checks names and types of passed arguments; returns the names passed.
    private mutating func checkArguments(_ passed: [(argument: LiquidPartialArgument, each: Bool)], to name: String,
                                         contract callee: LiquidTemplateContract, range: LiquidSourceRange?) -> Set<String> {
        for repeated in repeatedNames(in: range) {
            report(.duplicateArgument, .error, "Argument '\(repeated)' is passed to '\(name)' more than once.", range)
        }
        var seen: Set<String> = []
        for (argument, each) in passed {
            guard seen.insert(argument.name).inserted else { continue }
            guard let parameter = callee.parameter(named: argument.name) else {
                report(.unrecognizedArgument, .error, "'\(name)' declares no parameter '\(argument.name)'.", range)
                continue
            }
            guard let expected = parameter.type else { continue }
            var actual: ContractShape
            switch argument.value {
            case .literal(let value):
                guard argument.filters.isEmpty else { continue }
                if !each, validate(value, against: expected) == false {
                    report(.argumentType, .error,
                           "Argument '\(argument.name)' of '\(name)' is not valid for schema '\(expected)'.", range)
                    continue
                }
                actual = ContractShape.of(value)
            case .path:
                guard argument.filters.isEmpty, let index = argument.valueRead else { continue }
                actual = shape(of: inspection.reads[index])
            case .expression:
                continue
            }
            if each { actual = actual.element }
            if !actual.fits(shape(of: expected)) {
                report(.argumentType, .error,
                       "Argument '\(argument.name)' of '\(name)' must be \(expected), not \(actual.summary).", range)
            }
        }
        return seen
    }
}

private extension LiquidFieldPath.Step {
    var spelling: String {
        switch self {
        case .key(let key): key
        case .index(let index): "[\(index)]"
        case .dynamic: "[*]"
        }
    }
}

// MARK: - Shapes

/// A JSON value kind, in JSON Schema's `type` vocabulary.
internal enum ContractKind: String, Comparable, Hashable {
    case string, number, boolean, object, array, null
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

internal enum ContractTyping {
    /// Whether a default literal fits a declared type; nil when it cannot be told.
    static func literal(_ value: LiquidValue, matches type: LiquidContractType) -> Bool? {
        switch type {
        case .named: return nil
        default: return ContractShape.of(value).fits(.declared(type))
        }
    }
}

/// A subschema of a compiled JSON Schema, addressed by its document pointer.
/// `$ref` is followed through the targets Swift-JSON's compiler resolved.
internal struct SchemaNode {
    let schema: CompiledJSONSchema
    let pointer: JSONPointer
    let value: JSON

    init?(_ schema: CompiledJSONSchema) {
        guard let root = try? JSONPointer(parsing: "") else { return nil }
        self.schema = schema; self.pointer = root; self.value = schema.document.raw
    }
    private init(_ schema: CompiledJSONSchema, pointer: JSONPointer, value: JSON) {
        self.schema = schema; self.pointer = pointer; self.value = value
    }

    /// The subschema below this one at the given keyword path, such as `properties`, `title`.
    func child(_ tokens: String...) -> SchemaNode? {
        var value = self.value
        var pointer = self.pointer
        for token in tokens {
            if let object = value.objectValue, let next = object[token] { value = next }
            else if let array = value.arrayValue, let index = Int(token), array.indices.contains(index) { value = array[index] }
            else { return nil }
            guard let appended = try? pointer.appending(key: token) else { return nil }
            pointer = appended
        }
        guard value.objectValue != nil || value.booleanValue != nil else { return nil }
        return SchemaNode(schema, pointer: pointer, value: value)
    }

    /// Follows `$ref` within the schema's root resource, up to a bound.
    func resolved() -> SchemaNode {
        var node = self
        let root = try? schema.node().resourceURI
        for _ in 0..<32 {
            guard node.value.objectValue?["$ref"] != nil,
                  let view = try? schema.node(at: node.pointer),
                  let target = view.referenceTargets?.first(where: { $0.keyword.string == "$ref" }),
                  target.resourceURI == root,
                  let raw = try? schema.node(at: target.pointer).raw else { return node }
            node = SchemaNode(schema, pointer: target.pointer, value: raw)
        }
        return node
    }

    subscript(key: String) -> JSON? { value.objectValue?[key] }

    /// The kinds the `type` keyword admits; nil when it does not say.
    var kinds: Set<ContractKind>? {
        let node = resolved()
        func kind(_ name: String) -> [ContractKind] {
            name == "integer" ? [.number] : ContractKind(rawValue: name).map { [$0] } ?? []
        }
        if let name = node["type"]?.stringValue { return Set(kind(name)) }
        if let names = node["type"]?.arrayValue { return Set(names.compactMap(\.stringValue).flatMap(kind)) }
        if node["properties"] != nil { return [.object] }
        if node["items"] != nil { return [.array] }
        if let branches = node["anyOf"]?.arrayValue ?? node["oneOf"]?.arrayValue {
            var union: Set<ContractKind> = []
            let keyword = node["anyOf"] != nil ? "anyOf" : "oneOf"
            for index in branches.indices {
                guard let kinds = node.child(keyword, String(index))?.kinds else { return nil }
                union.formUnion(kinds)
            }
            return union
        }
        return nil
    }
}

internal enum ContractStep {
    case found(ContractShape)
    /// The key is absent; `closed` when the schema forbids other keys.
    case missing(closed: Bool, typeName: String?)
    /// A field read on a scalar.
    case misuse(ContractKind)
}

internal indirect enum ContractShape {
    /// Nothing is known.
    case any
    /// One of these kinds, nothing more.
    case kinds(Set<ContractKind>)
    /// An array of the element shape.
    case array(ContractShape)
    /// A schema, with the type name it came from.
    case schema(SchemaNode, name: String?)

    static func declared(_ type: LiquidContractType) -> ContractShape {
        switch type {
        case .string: .kinds([.string])
        case .number: .kinds([.number])
        case .boolean: .kinds([.boolean])
        case .object: .kinds([.object])
        case .array(let element): .array(declared(element))
        case .named: .any
        }
    }

    static func of(_ value: LiquidValue) -> ContractShape {
        switch value {
        case .null: .kinds([.null])
        case .bool: .kinds([.boolean])
        case .integer, .number: .kinds([.number])
        case .string: .kinds([.string])
        case .array: .kinds([.array])
        case .object: .kinds([.object])
        }
    }

    var kinds: Set<ContractKind>? {
        switch self {
        case .any: nil
        case .kinds(let kinds): kinds
        case .array: [.array]
        case .schema(let node, _): node.kinds
        }
    }

    var summary: String {
        switch self {
        case .schema(_, let name?): return name
        default:
            guard let kinds, !kinds.isEmpty else { return "unknown" }
            return kinds.sorted().map(\.rawValue).joined(separator: " or ")
        }
    }

    /// The shape of one element when iterated or passed with `for`.
    var element: ContractShape {
        switch self {
        case .array(let element): return element
        case .schema(let node, _):
            let resolved = node.resolved()
            if let items = resolved.child("items") { return .schema(items, name: nil) }
            return .any
        default: return .any
        }
    }

    /// Whether a value of this shape can be passed where `expected` is declared.
    /// Unknown on either side fits; nil is accepted for any type, as Liquid passes nil for absent values.
    func fits(_ expected: ContractShape) -> Bool {
        if case .schema(_, let mine?) = self, case .schema(_, let theirs?) = expected, mine == theirs { return true }
        guard let actual = kinds, let wanted = expected.kinds, !actual.isEmpty, !wanted.isEmpty else { return true }
        if actual.isSubset(of: [.null]) { return true }
        guard !actual.isDisjoint(with: wanted) else { return false }
        if case .array(let have) = self, case .array(let want) = expected { return have.fits(want) }
        return true
    }

    func step(_ step: LiquidFieldPath.Step) -> ContractStep {
        // `size` works on strings, arrays and objects; `first`/`last` on arrays.
        if case .key(let key) = step, key == "size", kinds.map({ !$0.isDisjoint(with: [.string, .array, .object]) }) ?? true,
           !(propertyDeclared(key)) {
            return .found(.kinds([.number]))
        }
        switch self {
        case .any:
            return .found(.any)
        case .kinds(let kinds):
            if kinds.contains(.object) || kinds.contains(.array) { return .found(.any) }
            if let kind = kinds.sorted().first(where: { $0 != .null }) { return .misuse(kind) }
            return .found(.any)
        case .array(let element):
            switch step {
            case .index: return .found(element)
            case .key("first"), .key("last"): return .found(element)
            default: return .found(.any)
            }
        case .schema(let node, let name):
            return Self.schemaStep(node.resolved(), step, name: name, depth: 0)
        }
    }

    private func propertyDeclared(_ key: String) -> Bool {
        guard case .schema(let node, _) = self else { return false }
        return node.resolved()["properties"]?.objectValue?[key] != nil
    }

    private static func schemaStep(_ node: SchemaNode, _ step: LiquidFieldPath.Step, name: String?, depth: Int) -> ContractStep {
        guard depth < 16 else { return .found(.any) }
        switch step {
        case .dynamic:
            return .found(.any)
        case .index:
            if let items = node.child("items") { return .found(.schema(items, name: nil)) }
            return .found(.any)
        case .key(let key):
            if (key == "first" || key == "last"), node.kinds?.contains(.array) == true { return .found(ContractShape.schema(node, name: name).element) }
            if let property = node.child("properties", key) { return .found(.schema(property, name: nil)) }
            if node["properties"]?.objectValue?[key] != nil { return .found(.any) }
            // Combinators: a branch that declares the key wins.
            var sawOpen = false
            for keyword in ["allOf", "anyOf", "oneOf"] {
                guard let branches = node[keyword]?.arrayValue else { continue }
                for index in branches.indices {
                    guard let branch = node.child(keyword, String(index)) else { continue }
                    switch schemaStep(branch.resolved(), step, name: nil, depth: depth + 1) {
                    case .found(let shape): return .found(shape)
                    case .missing(let closed, _): if !closed { sawOpen = true }
                    case .misuse: break
                    }
                }
            }
            if let kinds = node.kinds, !kinds.isEmpty, !kinds.contains(.object), !kinds.contains(.array) {
                return .misuse(kinds.sorted().first { $0 != .null } ?? .null)
            }
            if node["patternProperties"] != nil { return .found(.any) }
            let additionalKey = node["additionalProperties"] != nil ? "additionalProperties" : "unevaluatedProperties"
            let additional = node[additionalKey]
            switch additional {
            case .some(.boolean(false)):
                return .missing(closed: !sawOpen, typeName: name)
            case .some(let schema) where schema.objectValue != nil:
                return node.child(additionalKey).map { .found(.schema($0, name: nil)) } ?? .found(.any)
            case .some:
                return .found(.any)
            case .none:
                // Open by JSON Schema rules, but a schema that lists properties almost always means them all.
                guard node["properties"] != nil || node["allOf"] != nil || node["anyOf"] != nil || node["oneOf"] != nil
                else { return .found(.any) }
                return .missing(closed: false, typeName: name)
            }
        }
    }
}
