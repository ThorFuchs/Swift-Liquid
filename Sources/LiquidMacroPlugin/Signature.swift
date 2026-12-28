// SPDX-License-Identifier: Apache-2.0
//
// Reads an annotated function's signature and writes the closure body that adapts
// Liquid's evaluated arguments to it. Everything generated uses public `Liquid` API only.
#if Macros
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// A Swift type a parameter or result may have, with how it maps to `LiquidValue`.
struct LiquidMappedType {
    enum Base: String {
        case value = "LiquidValue"
        case string = "String"
        case integer = "Int64"
        case number = "Double"
        case bool = "Bool"
        case array = "[LiquidValue]"
        case object = "LiquidObject"
    }

    let base: Base
    let isOptional: Bool

    /// The `LiquidValue` accessor that reads this type, nil for `LiquidValue` itself.
    var accessor: String? {
        switch base {
        case .value: nil
        case .string: "stringValue"
        case .integer: "int64Value"
        case .number: "doubleValue"
        case .bool: "boolValue"
        case .array: "arrayValue"
        case .object: "objectValue"
        }
    }

    /// The kind as the core's argument messages name it.
    var kind: String {
        switch base {
        case .value: "a value"
        case .string: "a string"
        case .integer: "an integer"
        case .number: "a number"
        case .bool: "a boolean"
        case .array: "an array"
        case .object: "an object"
        }
    }

    /// Wraps a Swift value of this (non-optional) base type as a `LiquidValue`.
    func wrap(_ expression: String) -> String {
        switch base {
        case .value: expression
        case .string: "LiquidValue.string(\(expression))"
        case .integer: "LiquidValue.integer(\(expression))"
        case .number: "LiquidValue.number(\(expression))"
        case .bool: "LiquidValue.bool(\(expression))"
        case .array: "LiquidValue.array(\(expression))"
        case .object: "LiquidValue.object(\(expression))"
        }
    }

    /// Parses a type written in a signature; nil for an unsupported type.
    static func parse(_ type: TypeSyntax) -> LiquidMappedType? {
        if let optional = type.as(OptionalTypeSyntax.self) {
            return parse(optional.wrappedType).flatMap { $0.isOptional ? nil : LiquidMappedType(base: $0.base, isOptional: true) }
        }
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == "Optional",
           let argument = identifier.genericArgumentClause?.arguments.first,
           identifier.genericArgumentClause?.arguments.count == 1,
           case .type(let wrapped) = argument.argument {
            return parse(wrapped).flatMap { $0.isOptional ? nil : LiquidMappedType(base: $0.base, isOptional: true) }
        }
        let spelling = type.trimmedDescription
            .replacing(" ", with: "")
            .replacing("Liquid.", with: "")
            .replacing("Swift.", with: "")
        switch spelling {
        case "LiquidValue": return LiquidMappedType(base: .value, isOptional: false)
        case "String": return LiquidMappedType(base: .string, isOptional: false)
        case "Int64": return LiquidMappedType(base: .integer, isOptional: false)
        case "Double": return LiquidMappedType(base: .number, isOptional: false)
        case "Bool": return LiquidMappedType(base: .bool, isOptional: false)
        case "[LiquidValue]", "Array<LiquidValue>": return LiquidMappedType(base: .array, isOptional: false)
        case "LiquidObject": return LiquidMappedType(base: .object, isOptional: false)
        default: return nil
        }
    }
}

/// One parameter of an annotated function, classified.
struct LiquidParameter {
    enum Role {
        /// The filter input (the first parameter of a filter).
        case input
        /// A positional template argument, zero-based.
        case positional(Int)
        /// A named template argument.
        case named(String)
        /// The injected `LiquidFilterContext`.
        case context
        /// The injected `LiquidTagCall` (tags only).
        case call
    }

    let syntax: FunctionParameterSyntax
    let role: Role
    let type: LiquidMappedType?
    let defaultValue: String?
    /// The argument label to use in the call, nil for `_`.
    let callLabel: String?
}

enum LiquidMacroKind {
    case filter, tag
}

/// The analysed signature and the code that calls it.
struct LiquidSignature {
    let functionName: String
    let parameters: [LiquidParameter]
    let isAsync: Bool
    let isThrowing: Bool
    let result: LiquidMappedType?
    /// True when a filter returns `LiquidFilterResult` (origin-declaring filters).
    let returnsFilterResult: Bool
    /// The prefix that reaches the function from a static computed property: `Self.` or none.
    let callee: String

    var usesContext: Bool { parameters.contains { if case .context = $0.role { true } else { false } } }
    var positionalCount: Int { parameters.reduce(0) { if case .positional = $1.role { $0 + 1 } else { $0 } } }
    var namedArguments: [String] { parameters.compactMap { if case .named(let name) = $0.role { name } else { nil } } }
    var hasTemplateArguments: Bool { positionalCount > 0 || !namedArguments.isEmpty }

    /// Analyses a function declaration; returns nil after reporting every problem.
    static func analyse(_ function: FunctionDeclSyntax, kind: LiquidMacroKind,
                        in context: some MacroExpansionContext) -> LiquidSignature? {
        var problems: [Diagnostic] = []
        let isMember = context.lexicalContext.contains(where: isTypeContext)
        let modifiers = function.modifiers.map(\.name.tokenKind)
        if isMember && !modifiers.contains(.keyword(.static)) {
            let modifier = DeclModifierSyntax(name: .keyword(.static, trailingTrivia: .space))
            let fixed = function.with(\.modifiers, function.modifiers + [modifier])
            problems.append(Diagnostic(node: function.name, message: LiquidMacroMessage.notStatic(kind),
                                       fixIt: FixIt(message: LiquidMacroFixIt.addStatic,
                                                    changes: [.replace(oldNode: Syntax(function), newNode: Syntax(fixed))])))
        }
        if function.genericParameterClause != nil {
            problems.append(Diagnostic(node: function.name, message: LiquidMacroMessage.generic))
        }
        let effects = function.signature.effectSpecifiers
        let isAsync = effects?.asyncSpecifier != nil
        let isThrowing = effects?.throwsClause != nil

        var parameters: [LiquidParameter] = []
        var positional = 0
        var seenDefaultPositional = false
        var seenInput = false
        var named: Set<String> = []
        for parameter in function.signature.parameterClause.parameters {
            let label = parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName.text.trimmingBackticks
            let typeText = parameter.type.trimmedDescription.replacing("Liquid.", with: "")
            let defaultValue = parameter.defaultValue?.value.trimmedDescription
            if parameter.ellipsis != nil || parameter.type.is(AttributedTypeSyntax.self) {
                problems.append(Diagnostic(node: parameter.type, message: LiquidMacroMessage.unsupportedType(parameter.type.trimmedDescription)))
                continue
            }
            if typeText == "LiquidFilterContext" {
                parameters.append(LiquidParameter(syntax: parameter, role: .context, type: nil, defaultValue: nil, callLabel: label))
                continue
            }
            if typeText == "LiquidTagCall" {
                if kind == .filter {
                    problems.append(Diagnostic(node: parameter.type, message: LiquidMacroMessage.callInFilter))
                } else {
                    parameters.append(LiquidParameter(syntax: parameter, role: .call, type: nil, defaultValue: nil, callLabel: label))
                }
                continue
            }
            guard let mapped = LiquidMappedType.parse(parameter.type) else {
                if ["Int", "Int32", "UInt", "UInt64"].contains(typeText) {
                    problems.append(Diagnostic(node: parameter.type, message: LiquidMacroMessage.useInt64(typeText),
                                               fixIt: FixIt(message: LiquidMacroFixIt.useInt64, changes: [
                                                   .replace(oldNode: Syntax(parameter.type),
                                                            newNode: Syntax(TypeSyntax(IdentifierTypeSyntax(name: .identifier("Int64")))
                                                                .with(\.leadingTrivia, parameter.type.leadingTrivia)
                                                                .with(\.trailingTrivia, parameter.type.trailingTrivia)))
                                               ])))
                } else {
                    problems.append(Diagnostic(node: parameter.type, message: LiquidMacroMessage.unsupportedType(parameter.type.trimmedDescription)))
                }
                continue
            }
            if kind == .filter && !seenInput {
                seenInput = true
                if label != nil {
                    problems.append(Diagnostic(node: parameter.firstName, message: LiquidMacroMessage.labeledInput))
                }
                if defaultValue != nil {
                    problems.append(Diagnostic(node: parameter, message: LiquidMacroMessage.inputDefault))
                }
                parameters.append(LiquidParameter(syntax: parameter, role: .input, type: mapped, defaultValue: nil, callLabel: label))
                continue
            }
            if let label {
                let name = LiquidNames.snakeCase(label)
                if !named.insert(name).inserted {
                    problems.append(Diagnostic(node: parameter.firstName, message: LiquidMacroMessage.duplicateArgument(name)))
                }
                parameters.append(LiquidParameter(syntax: parameter, role: .named(name), type: mapped,
                                                  defaultValue: defaultValue, callLabel: label))
            } else {
                if defaultValue != nil || mapped.isOptional {
                    seenDefaultPositional = true
                } else if seenDefaultPositional {
                    problems.append(Diagnostic(node: parameter, message: LiquidMacroMessage.requiredAfterOptional))
                }
                parameters.append(LiquidParameter(syntax: parameter, role: .positional(positional), type: mapped,
                                                  defaultValue: defaultValue, callLabel: nil))
                positional += 1
            }
        }
        if kind == .filter && !seenInput {
            problems.append(Diagnostic(node: function.signature.parameterClause, message: LiquidMacroMessage.missingInput))
        }
        if parameters.filter({ if case .context = $0.role { true } else { false } }).count > 1
            || parameters.filter({ if case .call = $0.role { true } else { false } }).count > 1 {
            problems.append(Diagnostic(node: function.signature.parameterClause, message: LiquidMacroMessage.repeatedInjection))
        }

        var result: LiquidMappedType?
        var returnsFilterResult = false
        if let returnType = function.signature.returnClause?.type {
            let spelling = returnType.trimmedDescription.replacing("Liquid.", with: "")
            switch kind {
            case .filter:
                if spelling == "LiquidFilterResult" {
                    returnsFilterResult = true
                } else if let mapped = LiquidMappedType.parse(returnType) {
                    result = mapped
                } else {
                    problems.append(Diagnostic(node: returnType, message: LiquidMacroMessage.unsupportedResult(returnType.trimmedDescription)))
                }
            case .tag:
                if spelling != "String" && spelling != "Swift.String" {
                    problems.append(Diagnostic(node: returnType, message: LiquidMacroMessage.tagResult))
                }
            }
        } else {
            problems.append(Diagnostic(node: function.name, message: kind == .filter ? LiquidMacroMessage.missingFilterResult : LiquidMacroMessage.tagResult))
        }

        guard problems.isEmpty else {
            problems.forEach(context.diagnose)
            return nil
        }
        return LiquidSignature(functionName: function.name.text, parameters: parameters, isAsync: isAsync,
                               isThrowing: isThrowing, result: result, returnsFilterResult: returnsFilterResult,
                               callee: isMember ? "Self." : "")
    }

    /// Statements that check the argument count and names and bind each argument to `__liquidN`.
    func bindings(arguments: String) -> [String] {
        var lines: [String] = []
        lines.append("try \(arguments).rejectExtraPositional(beyond: \(positionalCount))")
        let names = namedArguments.map { "\"\($0)\"" }.joined(separator: ", ")
        lines.append("try \(arguments).rejectUnknownNamed([\(names)])")
        for (index, parameter) in parameters.enumerated() {
            guard let type = parameter.type else { continue }
            let variable = "__liquid\(index)"
            switch parameter.role {
            case .input:
                lines.append(contentsOf: bind(variable, from: "input", present: true, label: "input", type: type, defaultValue: nil))
            case .positional(let position):
                lines.append(contentsOf: bind(variable, from: "\(arguments).value(\(position))", present: false,
                                              label: "argument \(position + 1)", type: type, defaultValue: parameter.defaultValue))
            case .named(let name):
                lines.append(contentsOf: bind(variable, from: "\(arguments).value(named: \"\(name)\")", present: false,
                                              label: "argument '\(name)'", type: type, defaultValue: parameter.defaultValue))
            case .context, .call:
                break
            }
        }
        return lines
    }

    /// The call of the annotated function with every bound argument.
    func invocation(context: String, call: String?) -> String {
        let arguments = parameters.enumerated().map { index, parameter -> String in
            let value: String
            switch parameter.role {
            case .context: value = context
            case .call: value = call ?? context
            default: value = "__liquid\(index)"
            }
            return parameter.callLabel.map { "\($0): \(value)" } ?? value
        }
        let effects = (isThrowing ? "try " : "") + (isAsync ? "await " : "")
        return "\(effects)\(callee)\(functionName)(\(arguments.joined(separator: ", ")))"
    }

    /// Converts the function's result to the value a filter returns.
    func filterResult(_ expression: String) -> String {
        guard let result else { return expression }
        if result.isOptional {
            return "(\(expression)).map { \(result.wrap("$0")) } ?? LiquidValue.null"
        }
        return result.wrap(expression)
    }

    private func bind(_ variable: String, from source: String, present: Bool, label: String,
                      type: LiquidMappedType, defaultValue: String?) -> [String] {
        let swiftType = type.base.rawValue + (type.isOptional ? "?" : "")
        let message = "\(label) must be \(type.kind)"
        let missing = "\(label) is missing; expected \(type.kind)"
        let read: (String) -> String = { value in
            guard let accessor = type.accessor else { return "\(variable) = \(value)" }
            return "guard let __typed = \(value).\(accessor) else { throw LiquidCallbackFailure(\"\(message)\") }; \(variable) = __typed"
        }
        if present {
            if type.isOptional {
                return ["let \(variable): \(swiftType)",
                        "if \(source).isNull { \(variable) = nil } else { \(read(source)) }"]
            }
            if type.accessor == nil { return ["let \(variable): \(swiftType) = \(source)"] }
            return ["guard let \(variable) = \(source).\(type.accessor!) else { throw LiquidCallbackFailure(\"\(message)\") }"]
        }
        let fallback: String
        if let defaultValue {
            fallback = "\(variable) = \(defaultValue)"
        } else if type.isOptional {
            fallback = "\(variable) = nil"
        } else {
            fallback = "throw LiquidCallbackFailure(\"\(missing)\")"
        }
        if type.isOptional && type.base != .value {
            return ["let \(variable): \(swiftType)",
                    "if let __value = \(source) { if __value.isNull { \(variable) = nil } else { \(read("__value")) } } else { \(fallback) }"]
        }
        return ["let \(variable): \(swiftType)",
                "if let __value = \(source) { \(read("__value")) } else { \(fallback) }"]
    }
}

/// Whether a lexical context is a type or extension, whose functions must be `static`.
func isTypeContext(_ syntax: Syntax) -> Bool {
    syntax.is(StructDeclSyntax.self) || syntax.is(EnumDeclSyntax.self) || syntax.is(ClassDeclSyntax.self)
        || syntax.is(ActorDeclSyntax.self) || syntax.is(ExtensionDeclSyntax.self) || syntax.is(ProtocolDeclSyntax.self)
}

/// Reads the optional leading string literal of an attribute, such as `@LiquidFilter("money")`.
func literalName(of attribute: AttributeSyntax) -> (name: String?, node: Syntax?, ok: Bool) {
    guard case .argumentList(let arguments) = attribute.arguments,
          let first = arguments.first, first.label == nil else { return (nil, nil, true) }
    guard let literal = first.expression.as(StringLiteralExprSyntax.self),
          literal.segments.count == 1,
          case .stringSegment(let segment) = literal.segments.first else {
        return (nil, Syntax(first.expression), false)
    }
    return (segment.content.text, Syntax(first.expression), true)
}

/// The source text of a labeled attribute argument, such as `origin: .passthrough`.
func argumentText(_ label: String, of attribute: AttributeSyntax) -> String? {
    guard case .argumentList(let arguments) = attribute.arguments else { return nil }
    return arguments.first { $0.label?.text == label }?.expression.trimmedDescription
}

/// The string literals of an array-literal attribute argument, such as `replacingStandardFilters: ["where"]`.
func stringArray(_ label: String, of attribute: AttributeSyntax) -> [String] {
    guard case .argumentList(let arguments) = attribute.arguments,
          let array = arguments.first(where: { $0.label?.text == label })?.expression.as(ArrayExprSyntax.self) else { return [] }
    return array.elements.compactMap { element in
        guard let literal = element.expression.as(StringLiteralExprSyntax.self),
              case .stringSegment(let segment) = literal.segments.first else { return nil }
        return segment.content.text
    }
}
#endif
