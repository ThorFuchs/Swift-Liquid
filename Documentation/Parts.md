# Structured rendering with parts

`LiquidExtensionProfile.parts` (ADR 0006, issue #104) lets one template produce several
named parts, such as an e-mail's subject, text and HTML body, or the messages of a chat
prompt. Templates parsed without it reject the tag as unknown, so `.standard` templates
parse and render exactly as before.

```liquid
{% part 'subject' %}Order {{ order.id }}{% endpart %}
{% part 'text' %}Hello {{ customer.name }}, …{% endpart %}
{% part 'html' %}<p>Hello {{ customer.name | escape }}, …</p>{% endpart %}
```

```swift
let template = try LiquidTemplate(source, extensionProfile: .parts) // or .combining([.parts, .layouts])
let report = try await LiquidEngine().renderReport(template, context: context,
                                                   options: LiquidReportOptions(recordParts: .init()))
let subject = report.parts?.first { $0.name == "subject" }?.text
```

## The tag

- `{% part name %}…{% endpart %}` or `{% part name, key: value %}…{% endpart %}`. The name
  is an expression that must give a string, such as `'subject'` or `m.role`; named
  arguments become the part's attributes.
- The part's text stays in the output. Rendering a template with parts as a string gives
  the same result as without the tags, and output sinks and origins see the same bytes.
- Names may repeat, for example in a loop:

  ```liquid
  {% part 'system' %}Answer briefly.{% endpart %}
  {% for m in history %}{% part 'message', role: m.role %}{{ m.text }}{% endpart %}{% endfor %}
  ```

- Parts may nest. A nested part lists the index of its enclosing part as `parent`, and the
  enclosing part's text includes it.
- Text outside parts stays in the output and is not reported.

## Recording

`LiquidReportOptions(recordParts: LiquidPartRecording(maxParts:))` makes
`LiquidRenderReport.parts` a list of `LiquidPart`:

| Property | Meaning |
| --- | --- |
| `name` | the evaluated name |
| `attributes` | the evaluated named arguments, in written order |
| `text` | exactly the bytes the part added to the output |
| `parent` | index of the enclosing part, or nil |
| `source` | the `part` block in its template |
| `includeStack` | the `include` and `render` call sites from the root inward |

- Parts are listed in output order, also across partials, layouts and embeds, and nested
  parts in start order.
- More than `maxParts` parts (default 10,000) fail the render with a limit error.
- Recording combines with origins, read sets and an output sink in the same report.
- `LiquidPart.json` projects a part to `{"attributes":…,"name":…,"parent":…,"text":…}`
  (`parent` only for nested parts); `.array(try parts.map { try $0.json })` gives a JSON
  document of all parts.

## Where parts are refused

A part's text must be exactly what reaches the output, so a part cannot render where the
output of its surroundings is not passed on unchanged:

- inside `capture` or `ifchanged`,
- inside the body of an application tag (its callback may change or drop the text),
- in content that a layout passes on as `{{ block.super }}`, which may be output several
  times or not at all.

A part written directly inside `capture`, `ifchanged` or an application tag is a syntax
error; one reached there through a partial, or through `block.super`, fails the render. A
part may contain application tags, `capture` and anything else.

## With layouts

Parts and blocks are independent and combine: a layout can define the parts that pages
fill through blocks.

```liquid
{% part 'subject' %}{% block subject %}{% endblock %}{% endpart %}
{% part 'html' %}<html><body>{% block %}{% endblock %}</body></html>{% endpart %}
```

A page's loose content renders before its layout, but its parts are listed where the
content lands in the layout. A layout without an anonymous block drops that content and
its parts.

## Guarantees

- Without `recordParts` a part only renders its body; it does not force the asynchronous
  render path. Recording runs on the asynchronous path, like origins and read sets.
- Part rendering is charged to the render budget like other block tags.
- Inspection lists literal part names in `partNames` and sets `hasDynamicPartNames` for
  other names; the tag is not listed in `customTagNames`.

## Not included

Part boundaries in an output sink and byte ranges of parts within the output. From 4.3,
`liquid render --parts` prints the parts as JSON (see the [CLI reference](CLI.md)). Prompt-specific features (token budgets, model adapters) belong in a separate
consumer package.
