# Liquid language contract

The 1.0 target is the open-source Shopify Liquid core, with the pinned 5.14.1
Ruby implementation as a reference. It is separate from Shopify's hosted theme
objects, tags, and commerce filters. Shopify documents that distinction in
[Liquid variations](https://shopify.github.io/liquid/basics/variations/).

Standard surface:

| Area | Features |
| --- | --- |
| Output | Variables, dot/bracket lookup, negative array indices, filter pipelines, whitespace control |
| Values | Strings, integers, floats, booleans, nil/null, ordered objects, arrays, ranges, blank/empty comparison literals |
| Conditions | if/elsif/else, unless, case/when, comparison, contains, right-associative and/or |
| Iteration | for/else, limit, offset/continue, reversed, forloop, tablerow, cycle, break, continue |
| Variables | assign, capture, increment, decrement; separate counter namespace |
| Composition | include shared scope, render isolated scope, explicit partial source maps |
| Utility tags | raw, comment, inline comment, doc, echo, liquid, ifchanged |
| Filters | Standard string, HTML, URL, Base64, numeric, date, and array filters, including squish and remove_last |

Opt-in profiles add syntax outside this surface: application filters and tags
([custom tags](CustomTags.md)), the [Jekyll profile](Jekyll.md), and
[layouts and slots](Layouts.md) (`layout`, `block`, `embed`), and
[structured rendering](Parts.md) (`part`).

`tablerow` evaluates its `cols`, `offset` and `limit` expressions at render
time. Like Shopify's table-row tag, it coerces string attributes through their
integer prefix and emits an empty row for an empty, non-nil collection. Its
`col_last` indicates the configured last column, including in a partial row.
`for` bounds may also read properties and indexed values at render time.

In lax and strict modes, `cycle` uses a leading expression in a
comma-separated fragment even if that fragment has trailing tokens. Strict2
validates the full cycle markup.

For an unfiltered output expression, lax mode also retains a complete leading
expression when it is followed by one identifier, number, string or `=`, or by
a whitespace-separated terminal `!`, `<`, `>` or `-`. Strict and strict2 continue
to reject that markup.
The same bounded single-token rule applies to unfiltered lax assignment values.
Lax and strict `case`/`when` operands retain their leading expression when
trailing markup follows; in original source, contiguous `foo=bar` and `foo=>bar`
lookup fragments follow Ruby's legacy lookup behavior. Strict2 keeps its full-markup
validation.

The `where` filter accepts a single object as well as an array; for string
items, its property argument is a substring lookup, including an empty string.

Inline `#` comments allow blank continuation lines. Once comment markup has
started, each nonblank continuation line must begin with `#`; an invalid line
produces a syntax error. The first markup line follows whitespace after the tag
name, including any intervening newlines.

An isolated `render` retains the original host inputs, with explicit bindings
shadowing those inputs locally. Caller assignments, captures, generated loop
locals and counters do not cross into it. Nested render sees the original inputs,
not the outer partial's local bindings. `include` continues to share caller state.
With the default `templates:` APIs, `include` evaluates its template-name
expression first, as Shopify Liquid does; nil and other non-string names fail.
Named `include` attributes are evaluated in source order, with earlier values
available to later attributes. These temporary values do not escape the include.
The explicit byte-exact `registry:` profile retains its documented
literal-first simple-name selection.
For source dictionaries, all supplied bytes are admitted against the shared
source limit before rendering, and a selected partial is parsed on first use
within that invocation. The byte-exact registry continues eager preparation.
Following Shopify Liquid, `include` is not allowed inside a `render` subtree;
use `render` for nested partials there. This also applies to nested renders.
Within each scope, an initialized increment/decrement counter shadows a host
input of the same name; an explicit Liquid assignment remains visible above it.
Lax and strict parsing admit an empty counter name; strict2 requires a name.
Loop interrupts remain inside an isolated `render`; `include` shares the
caller's interrupt flow. Output produced before an interrupt is retained.
For `include ... for`, output from earlier partial iterations is retained too,
and the temporary iteration binding is restored when the interrupt propagates.
See the [adopted host-input decision](Records/Conformance/LQ1-R3/RENDER-GLOBALS-ADR.md).

A case evaluates its current operand before each when value, in source order.
Earlier branch bodies can change that operand. Comma/or alternatives each compare
again, and an else tests only preceding matches without evaluating the operand.
See [case evaluation](Records/Conformance/LQ1-R3/CASE-REEVALUATION.md) for the pinned Ruby rule and evidence.

Only nil and false are falsy. Output is not automatically HTML-escaped. Logical
operators associate right to left. `blank` and `empty` are distinct comparison
literals; they do not resolve an identically named input property unless followed
by access segments. Literal object entries and JSON object entries retain order.

Unknown filters leave their input unchanged by default, as in open-source Liquid.
`LiquidEngine(strictFilters: true)` makes them errors. Rhoe extension filters are
treated as unknown filters. Unknown tags are syntax errors. `LiquidSyntaxMode`
selects lax, strict, or strict2 parsing; the fixture runner preserves these modes.
Lax parsing ignores empty filter segments; strict and strict2 reject them.

The 1.1 [custom-filter API](CustomFilters.md) lets a host explicitly
provide additional names for one engine. Empty configuration preserves the 1.0
surface. Standard names and aliases cannot be overridden, and template parsing
does not retain host callbacks or gain a second dialect.

The supported numeric domain is signed 64-bit `Int64` plus finite binary `Double`,
rather than Ruby's arbitrary-precision integers. The integer domain is the same on
every platform, including 32-bit `wasm32` and watchOS `arm64_32`
([ADR 0003](Architecture/Decisions/ADR-0003-Platform-Independent-Integer-Domain.md)).
JSON values outside `Int64` may round to Double; strings are appropriate when exact large-decimal representation matters.
Numeric overflow/non-finite input must fail as an operational error, never crash.
Floating-point division by zero can produce invocation-local `Infinity`,
`-Infinity`, or `NaN` as in Ruby Liquid; these are not admitted as host inputs
or passed through the finite typed custom-filter boundary.
String sizes, splitting, first/last access, and slicing use Unicode code points.
`truncatewords` recognizes Ruby's ASCII word separators; non-ASCII whitespace
inside a word remains part of that word. Numeric sorting of object properties
compares numeric values rather than their rendered strings.
Keys and equality retain Unicode scalar spelling. Template output concatenates
array elements and presents objects using Ruby-style inspection, including nested
strings, arrays and null values. Case mapping uses the native
Unicode implementation. Dates accept whole-second epochs, complete ISO and
ordinal dates, English month names, RFC and asctime forms. Timezone-free input
uses UTC; explicit offsets and
parsed decimal fractions are preserved. Calendar years are bounded to 1...9999.
Ruby Date's loose grammar and Time.parse's defaults are implemented, including
partial dates and embedded fragments. See [dates](Dates.md) for the UTC hosting
policy, reference clock, coercion, and supported range. Integer `size` is the 64-bit storage
width, 8 bytes, on every platform.

Finite limits can reject an otherwise valid template. The raising render API throws on syntax/runtime failures and quota exhaustion;
cancellation remains `CancellationError`. Explicit diagnostic rendering can
recover Liquid runtime errors while retaining every diagnostic; see
[errors and recovery](Errors.md).
Relational comparisons involving `nil` return false, while equality and
inequality retain their usual Liquid behavior.

These limits are policy, not language invalidity. They do not certify a process
sandbox, wall-clock deadline, or memory ceiling.

The golden suite is evidence of tested behavior, not a formal proof that every
possible Liquid program agrees with Shopify. Known or newly discovered
differences must be documented in [conformance evidence](Conformance.md) and
resolved or explicitly scoped before a stable compatibility claim is released.

Range dot commands `first`, `last` and `size` read admitted endpoints and count.
For `(5..1)` they return `5`, `1`, `0`; iteration remains empty. Bracket strings
are key lookups and do not invoke range commands. See the
[reference-backed range decision](Records/Conformance/LQ1-R3/RANGE-PROPERTIES.md) for scope and limits.
