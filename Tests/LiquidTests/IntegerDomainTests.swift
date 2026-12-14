// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

// ADR-0003: Liquid integers are 64-bit on every platform, including wasm32 and
// watchOS arm64_32, where the native `Int` is 32 bits wide. These cases pin the
// boundaries that differ between the two widths and run through the public engine.
@Suite("Platform-independent integer domain", .liquidTimeLimit(.minutes(1)))
struct IntegerDomainTests {
    @Test func arithmeticCrossesThe32BitBoundary() async throws {
        let engine = LiquidEngine()
        #expect(try await engine.render(template: "{{ 2147483647 | plus: 1 }}") == "2147483648")
        #expect(try await engine.render(template: "{{ -2147483648 | minus: 1 }}") == "-2147483649")
        #expect(try await engine.render(template: "{{ 65536 | times: 65536 }}") == "4294967296")
        #expect(try await engine.render(template: "{{ 4294967296 | divided_by: 2 }}") == "2147483648")
        #expect(try await engine.render(template: "{{ 4294967297 | modulo: 4294967296 }}") == "1")
        #expect(try await engine.render(template: "{{ -4294967296 | abs }}") == "4294967296")
        let context: LiquidObject = ["value": .integer(Int64(Int32.max) + 1)]
        #expect(try await engine.render(template: "{{ value | plus: 1 }}", context: context) == "2147483649")
    }

    @Test func the64BitBoundsAreExact() async throws {
        let engine = LiquidEngine()
        #expect(try await engine.render(template: "{{ 9223372036854775807 }}|{{ -9223372036854775808 }}")
            == "9223372036854775807|-9223372036854775808")
        await #expect(throws: LiquidError.self) {
            try await engine.render(template: "{{ 9223372036854775807 | plus: 1 }}")
        }
        await #expect(throws: LiquidError.self) {
            try await engine.render(template: "{{ -9223372036854775808 | minus: 1 }}")
        }
        await #expect(throws: LiquidError.self) {
            try await engine.render(template: "{{ 9223372036854775808 | plus: 0 }}")
        }
    }

    @Test func runtimeProducedIntegersShareTheDomain() async throws {
        let engine = LiquidEngine()
        let items: LiquidValue = [1, 2, 3]
        #expect(try await engine.render(template: "{{ items | size | times: 4294967296 }}", context: ["items": items])
            == "12884901888")
        #expect(try await engine.render(template: "{% increment c %}{% increment c %}{% if c > 0 %}{{ c | times: 4294967296 }}{% endif %}")
            == "018589934592")
        #expect(try await engine.render(template: "{% for i in (1..2) %}{{ forloop.length | times: 4294967296 }},{% endfor %}")
            == "8589934592,8589934592,")
        #expect(try await engine.render(template: "{{ 'abc' | size | plus: 2147483647 }}") == "2147483650")
    }

    @Test func dateSecondsBeyond2038() async throws {
        let engine = LiquidEngine()
        #expect(try await engine.render(template: "{{ 2147483648 | date: '%Y-%m-%d %H:%M:%S' }}") == "2038-01-19 03:14:08")
        #expect(try await engine.render(template: "{{ 4102444800 | date: '%Y-%m-%d' }}") == "2100-01-01")
        #expect(try await engine.render(template: "{{ '2100-01-01T00:00:00Z' | date: '%s' }}") == "4102444800")
    }

    @Test func sizesAndIndicesNarrowWithoutTrapping() async throws {
        let engine = LiquidEngine()
        let items: LiquidValue = [1, 2, 3]
        #expect(try await engine.render(template: "{{ 'abc' | slice: 1, 9223372036854775807 }}") == "bc")
        #expect(try await engine.render(template: "{{ 'abc' | slice: -9223372036854775808, 2 }}") == "")
        #expect(try await engine.render(template: "{{ 'abc' | truncate: 9223372036854775807 }}") == "abc")
        #expect(try await engine.render(template: "{{ 'a b c' | truncatewords: 4294967296 }}") == "a b c")
        #expect(try await engine.render(template: "{% for i in items limit: 9223372036854775807 %}{{ i }}{% endfor %}", context: ["items": items])
            == "123")
        #expect(try await engine.render(template: "{% for i in items offset: 4294967296 %}{{ i }}{% endfor %}", context: ["items": items])
            == "")
        #expect(try await engine.render(template: "{{ items[4294967296] }}|{{ items[-4294967296] }}", context: ["items": items]) == "|")
    }
}
