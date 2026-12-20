// SPDX-License-Identifier: Apache-2.0
@testable import Liquid
import Testing

// The compiler's validation walk collects the application filter names a
// template calls; the synchronous-path decision relies on that set.
@Test("Parsed templates record only the application filters they call")
func parsedTemplatesRecordApplicationFilterNames() throws {
    let template = try LiquidTemplate("""
        {{ title | upcase | shout }}{% if items %}{{ items | join: ', ' | whisper: 'x' | h }}{% endif %}\
        {% for item in items %}{{ item | default: other | loud }}{% endfor %}{% assign x = 'a' | append: 'b' %}
        """)
    #expect(template.calledFilters == [ScalarKey("shout"), ScalarKey("whisper"), ScalarKey("loud")])
    #expect(template.calledFilters == calledFilterNames(template.ast))
    #expect(try LiquidTemplate("{{ a | upcase }}{{ b | date: '%Y' }}").calledFilters.isEmpty)
}

// 4.0.1 parse fast paths must classify exactly like the lists they replace.
@Test("Reserved header keywords keep their exact spellings")
func reservedHeaderKeywordsKeepExactSpellings() {
    let reserved = ["if", "in", "is", "or", "and", "for", "raw", "case", "echo", "else", "when", "with",
                    "break", "cycle", "elsif", "empty", "endif", "assign", "endfor", "endraw", "liquid",
                    "render", "unless", "capture", "comment", "endcase", "include", "contains", "continue",
                    "endblock", "endmacro", "tablerow", "decrement", "endliquid", "endunless", "increment",
                    "endcapture", "endcomment", "endtablerow"]
    for word in reserved { #expect(SOFilterNameGrammar.headerKeyword(word) == word) }
    #expect(SOFilterNameGrammar.headerKeyword("elseif") == "elsif")
    #expect(SOFilterNameGrammar.headerKeyword("else_if") == "elsif")
    for word in ["", "i", "IF", "Raw", "item", "title", "iff", "endtablerows", "endtablero", "forloop",
                 "émpty", "with?", "and-or", "contains_x"] {
        #expect(SOFilterNameGrammar.headerKeyword(word) == nil)
    }
}

@Test("Parse-time filter classification matches the standard filter lists")
func parseTimeFilterClassificationMatchesLists() {
    let names = Array(standardFilterNames) + ["shout", "json", "slugify", "Upcase", "escapé", "h1", "", "where_exp"]
    for name in names {
        let filter = Filter(name: InlineString(name))
        #expect(filter.isStandard == standardFilterNames.contains(name))
        #expect(filter.inspectsStringInput == stringInspectingFilterNames.contains(name))
        #expect(filter.builtinKind == Filter.builtinKind(for: InlineString(name)))
    }
}
