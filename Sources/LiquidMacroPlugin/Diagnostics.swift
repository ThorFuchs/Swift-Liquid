// SPDX-License-Identifier: Apache-2.0
#if Macros
import SwiftDiagnostics

/// Compile-time errors of the extension macros.
enum LiquidMacroMessage: DiagnosticMessage {
    case notFunction(String)
    case notStatic(LiquidMacroKind)
    case generic
    case unsupportedType(String)
    case useInt64(String)
    case labeledInput
    case inputDefault
    case missingInput
    case callInFilter
    case repeatedInjection
    case duplicateArgument(String)
    case requiredAfterOptional
    case unsupportedResult(String)
    case missingFilterResult
    case tagResult
    case nameNotLiteral
    case invalidFilterName(String)
    case invalidTagName(String)
    case standardFilter(String)
    case standardTag(String)
    case originWithResult
    case rawMarkupArguments
    case notType
    case invalidProfileName(String)
    case duplicateFilter(String)
    case duplicateTag(String)

    var message: String {
        switch self {
        case .notFunction(let macro):
            "@\(macro) applies to a function"
        case .notStatic(let kind):
            "a Liquid \(kind == .filter ? "filter" : "tag") inside a type must be a static function"
        case .generic:
            "a Liquid filter or tag cannot be generic"
        case .unsupportedType(let type):
            "'\(type)' is not a Liquid value; use LiquidValue, String, Int64, Double, Bool, [LiquidValue], LiquidObject or an optional of one"
        case .useInt64(let type):
            "Liquid integers are Int64 on every platform (ADR 0003); '\(type)' would differ on 32-bit WASI"
        case .labeledInput:
            "the first parameter receives the filter input and must be unlabeled ('_')"
        case .inputDefault:
            "the filter input always exists and cannot have a default value"
        case .missingInput:
            "a Liquid filter needs a first parameter for its input"
        case .callInFilter:
            "LiquidTagCall is only available to tags; filters take LiquidFilterContext"
        case .repeatedInjection:
            "LiquidFilterContext and LiquidTagCall may each appear at most once"
        case .duplicateArgument(let name):
            "two parameters map to the named argument '\(name)'"
        case .requiredAfterOptional:
            "a required positional argument cannot follow an optional one"
        case .unsupportedResult(let type):
            "'\(type)' is not a filter result; return LiquidValue, String, Int64, Double, Bool, [LiquidValue], LiquidObject, an optional of one, or LiquidFilterResult"
        case .missingFilterResult:
            "a Liquid filter must return a value"
        case .tagResult:
            "a Liquid tag must return its output as String"
        case .nameNotLiteral:
            "the Liquid name must be a string literal"
        case .invalidFilterName(let name):
            "'\(name)' is not a valid Liquid filter name"
        case .invalidTagName(let name):
            "'\(name)' is not a valid Liquid tag name: use a lowercase identifier that does not start with 'end'"
        case .standardFilter(let name):
            "'\(name)' is a standard filter; list it in @LiquidExtension(replacingStandardFilters:) to replace it"
        case .standardTag(let name):
            "'\(name)' is a standard tag; only 'include' can be replaced, through @LiquidExtension(replacingStandardTags:)"
        case .originWithResult:
            "a filter returning LiquidFilterResult declares each origin itself; remove 'origin:'"
        case .rawMarkupArguments:
            "a tag with raw markup receives no arguments; read call.markup instead"
        case .notType:
            "@LiquidExtension applies to an enum, struct, class or actor"
        case .invalidProfileName(let name):
            "'\(name)' is not a valid extension profile name: use dot-separated lowercase identifiers other than standard, layouts and parts"
        case .duplicateFilter(let name):
            "the filter '\(name)' is defined twice"
        case .duplicateTag(let name):
            "the tag '\(name)' is defined twice"
        }
    }

    var diagnosticID: MessageID { MessageID(domain: "LiquidMacros", id: String(describing: self).prefix { $0 != "(" }.description) }
    var severity: DiagnosticSeverity { .error }
}

enum LiquidMacroFixIt: FixItMessage {
    case addStatic
    case useInt64

    var message: String {
        switch self {
        case .addStatic: "Make it static"
        case .useInt64: "Use Int64"
        }
    }

    var fixItID: MessageID { MessageID(domain: "LiquidMacros", id: "\(self)") }
}
#endif
