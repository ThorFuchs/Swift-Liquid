// SPDX-License-Identifier: Apache-2.0
// SP03.5D2A: retained native diagnostic identity; no production cutover.
import Foundation

private struct OriginControlFailure: Error, CustomStringConvertible {
    let description: String
}
private func require(_ value: Bool, _ why: String) throws {
    if !value { throw OriginControlFailure(description: why) }
}

private func capture(_ text: String, identity: DiagnosticSourceIdentity,
                     mode: LiquidSyntaxMode) throws -> SONativeDiagnostic {
    do {
        let invocation = try SONativeInvocation(text: text, name: "untrusted-harness-label",
                                                diagnosticIdentity: identity, limits: .default)
        _ = try invocation.finishRetainingDiagnostics(mode: mode)
        throw OriginControlFailure(description: "Rejected input published an AST")
    } catch let diagnostic as SONativeDiagnostic { return diagnostic }
}

private func projected(_ text: String, identity: DiagnosticSourceIdentity,
                       mode: LiquidSyntaxMode) throws -> String {
    do {
        let invocation = try SONativeInvocation(text: text, name: "another-label",
                                                diagnosticIdentity: identity, limits: .default)
        _ = try invocation.finish(mode: mode)
        throw OriginControlFailure(description: "Projected input published an AST")
    } catch let error as LiquidError { return error.description }
}

@main struct NativeDiagnosticOriginControls {
    static func main() throws {
        let identities: [DiagnosticSourceIdentity] = [
            .anonymous, .root, .partial(ScalarKey("é")), .partial(ScalarKey("e\u{301}"))
        ]
        try require(identities[2] != identities[3], "Exact stored key collapsed")
        let prefix = "é\r\n😀\t"
        let markup = "{{ 'x' | append: $unknown }}"
        let bracket = "{{ x[0 }}"
        let quote = "{{ 'x' | append: 'unterminated }}"
        let base = prefix.utf8.count
        let position = DiagnosticSourcePosition(line: 2, column: 3)
        var mapped = 0, unmapped = 0, projections = 0, success = 0, operational = 0

        for identity in identities {
            let lex = try capture(prefix + markup, identity: identity, mode: .strict2)
            guard case .lexical(.unexpectedCharacter("$", let offset, .resolved(let origin)?)) = lex.reason else {
                throw OriginControlFailure(description: "Expected retained mapped lexical error")
            }
            let dollarOffset = base + "{{ 'x' | append: ".utf8.count
            try require(lex.sourceIdentity == identity && origin.sourceIdentity == identity &&
                        origin.construct == (base..<(base + markup.utf8.count)) &&
                        origin.markup == ((base + 2)..<(base + markup.utf8.count - 2)) &&
                        offset == dollarOffset && origin.offending == (dollarOffset..<(dollarOffset + 1)) &&
                        origin.anchor == base && origin.position == position &&
                        origin.contextText.utf8.elementsEqual(markup.dropFirst(2).dropLast(2).utf8),
                        "Mapped lexical custody differs")
            mapped += 1

            let token = try capture(prefix + bracket, identity: identity, mode: .strict2)
            guard case .parser(.expectedToken(.rightBracket, got: .variableEnd, origin: .resolved(let tokenOrigin)?)) = token.reason else {
                throw OriginControlFailure(description: "Expected retained mapped expected-token error")
            }
            let close = base + bracket.utf8.count - 2
            try require(token.sourceIdentity == identity && tokenOrigin.sourceIdentity == identity &&
                        tokenOrigin.construct == (base..<(base + bracket.utf8.count)) &&
                        tokenOrigin.markup == ((base + 2)..<close) &&
                        tokenOrigin.offending == (close..<(close + 2)) &&
                        tokenOrigin.anchor == base && tokenOrigin.position == position,
                        "Mapped token custody differs")
            mapped += 1

            let terminal = try capture(prefix + quote, identity: identity, mode: .strict2)
            guard case .lexical(.unexpectedCharacter("'", let quoteOffset, .resolved(let quoteOrigin)?)) = terminal.reason else {
                throw OriginControlFailure(description: "Expected retained rejection-only frame error")
            }
            let expectedQuote = base + "{{ 'x' | append: ".utf8.count
            try require(terminal.sourceIdentity == identity && quoteOrigin.sourceIdentity == identity &&
                        quoteOrigin.construct == (base..<(base + quote.utf8.count)) &&
                        quoteOrigin.markup == ((base + 2)..<(base + quote.utf8.count - 2)) &&
                        quoteOffset == expectedQuote && quoteOrigin.offending == (expectedQuote..<(expectedQuote + 1)) &&
                        quoteOrigin.anchor == base && quoteOrigin.position == position,
                        "Rejection-only frame custody differs")
            mapped += 1

            let strict = try capture(prefix + quote, identity: identity, mode: .strict)
            guard case .lexical(.unterminatedString(let strictOffset)) = strict.reason else {
                throw OriginControlFailure(description: "Expected retained unmapped terminal error")
            }
            try require(strict.sourceIdentity == identity && strictOffset == expectedQuote,
                        "Unmapped rejection lost logical identity or raw offset")
            guard let error = strict.projected() as? LiquidError,
                  case .syntax(let message, let line, let column) = error else {
                throw OriginControlFailure(description: "Unmapped projection was not public syntax")
            }
            try require(message == "Unterminated string literal" && line == nil && column == nil,
                        "Unmapped projection invented a location")
            unmapped += 1

            for (text, mode, evidence) in [(prefix + markup, LiquidSyntaxMode.strict2, lex),
                                          (prefix + bracket, .strict2, token),
                                          (prefix + quote, .strict2, terminal),
                                          (prefix + quote, .strict, strict)] {
                let actual = try projected(text, identity: identity, mode: mode)
                try require(actual == String(describing: evidence.projected()), "Public projection changed")
                projections += 1
            }

            let good = try SONativeInvocation(text: "{{ 'ok' }}", name: "untrusted-harness-label",
                                               diagnosticIdentity: identity, limits: .default)
            let result = try good.finishRetainingDiagnostics(mode: .strict2)
            try require(result.tape.sourceBuffer.identity.diagnosticIdentity == identity &&
                        result.template.source.utf8.elementsEqual("{{ 'ok' }}".utf8),
                        "Sealed successful source lost custody")
            success += 1
        }

        // Exhaustion may not be caught and repackaged as a diagnostic.
        do {
            let invocation = try SONativeInvocation(text: markup, name: "limited",
                diagnosticIdentity: .root, limits: .default, workCeiling: 0)
            _ = try invocation.finishRetainingDiagnostics(mode: .strict2)
            throw OriginControlFailure(description: "Zero work admitted")
        } catch LiquidError.limitExceeded(let resource) {
            try require(resource == "parseWork", "Unexpected limit resource")
            operational += 1
        }
        print("native-diagnostic-origin-controls-ok mapped=\(mapped) unmapped=\(unmapped) projections=\(projections) success=\(success) operational=\(operational)")
    }
}
