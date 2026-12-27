# ADR 0006: Structured rendering with parts

- Status: accepted by the maintainer on 2026-12-26. Target: 4.3; released in 4.2. Additive.
- Issue: #104 (lighthouse B of 5.0). Related: #119 (JSON output), #110 (typed templates),
  ADR 0004, ADR 0005, the 4.1 report observers (output origins, read sets, output sink).
- This record is the explicit scope decision that AGENTS.md requires for extensions.

## Context

Hosts often need more than one string from one template: an e-mail's subject, text and
HTML body; a page's head and body; a prompt's system and user messages. Today they render
several templates or split the output by convention.

A first prototype built a `part` tag on the public tag API of ADR 0004 and collected parts
per render. It worked for loops and partials but showed three problems that only the core
can solve:

- The layouts profile renders a page's loose content (and an embed body) before the layout
  that places it, so parts were listed in render order, not output order.
- `{{ block.super }}` renders the replaced content before the replacement.
- Nested parts were recorded when they ended, not when they started.

It also listed parts inside `capture` and `ifchanged` whose text never reached the output.
Shopify themes already have `{% section 'name' %}` (renders a theme section file).

## Decision

1. A built-in profile `LiquidExtensionProfile.parts` (component name `parts`, now reserved)
   with one block tag: `{% part name, key: value %}…{% endpart %}`. The name is an
   expression that gives a string; named arguments become attributes. The tag is called
   `part`, not `section`, to avoid the Shopify theme tag.
2. The output does not change. A part renders its body in place; a template renders to
   the same string with or without the tags, so previews, sinks and origins see nothing new.
3. Recording is a report observer like origins and read sets:
   `LiquidReportOptions(recordParts:)` makes `LiquidRenderReport.parts` an ordered
   `[LiquidPart]` (name, attributes, text, parent index, source range, include stack).
   Without the option, nothing is recorded and the synchronous path stays available.
4. Parts are listed in output order, also across partials, layouts and embeds; names may
   repeat. Nested parts are allowed and listed in start order with their parent.
5. A part's text is exactly the bytes it adds to the output. Parts are therefore refused
   where the core does not pass a body's output on unchanged: inside `capture`,
   `ifchanged`, application tag bodies, and content passed on as `{{ block.super }}`.
   Written there directly, that is a syntax error; reached through a partial, a render
   error. Text outside parts stays in the output and is not reported.
6. Implemented in the core next to the layout tags: the same internal tag marker, a
   parse-time check, a renderer barrier counter, and a recorder that detaches the parts of
   pre-rendered default-slot content and splices them in where that content lands. No
   second render path: a part body renders like a `block` body.
7. Public API: `LiquidExtensionProfile.parts`, `LiquidPartRecording`, `LiquidPart` with a
   JSON projection, `LiquidReportOptions.recordParts`, `LiquidRenderReport.parts`,
   `LiquidTemplateInspection.partNames` and `.hasDynamicPartNames`. Errors use the
   existing error types; own diagnostic codes wait for 5.0 (#103).
8. Not included: part boundaries in the output sink, byte ranges of parts in the output
   (possible later as an index on origin segments), a CLI switch, and prompt-specific
   features, which belong in a separate consumer package.

## Consequences

- #119 is answered for named parts: the parts list projects to JSON with texts as strings,
  so escaping and number rules (ADR 0003) do not apply. JSON values as output stay with a
  future output mode.
- Recording parts also enables the internal origin machinery for include stacks, at the
  cost of a recorded report (like read sets); plain renders are unaffected.
- Typed templates can declare parts in `{% doc %}` later (`@part name - description`).
- Documentation/Parts.md is the contract for the profile.
