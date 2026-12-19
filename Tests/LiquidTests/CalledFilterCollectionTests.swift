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
