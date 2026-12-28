# Typed templates

A template can declare its inputs in its first `{% doc %}` block. Swift Liquid reads
that block as the template's **contract**, checks templates and `render` calls
against it, exports it as JSON Schema and can run the check at build time.
Everything here is opt-in and syntactic: parsing and rendering never read the
contract, and a check never renders.

Status: additive part of typed templates, new in 4.2 (#110). New diagnostic codes and
report integration follow in 5.0 (#103).

## Declaring a contract

The syntax is [Shopify LiquidDoc](https://shopify.dev/docs/storefronts/themes/tools/liquid-doc);
templates written for Shopify need no change.

```liquid
{% doc %}
  Card for one blog post.

  @param {post} entry - The post to show
  @param {string} [variant="compact"] - Layout
  @param {string[]} [tags]
  @slot footer - Below the card
  @example
  {% render 'card', entry: post, variant: 'wide' %}
{% enddoc %}
```

| Form | Meaning |
| --- | --- |
| `@param {type} name - text` | A required input |
| `@param {type} [name]` | An optional input |
| `@param {type} [name=literal]` | An optional input with a default (Swift Liquid extension, JSDoc spelling) |
| `string`, `number`, `boolean`, `object` | Basic types; `number` covers `Int64` and decimals |
| `T[]` | An array of `T`; one dimension only |
| any other name, such as `post` | A named type; the host maps it to a JSON Schema |
| no type | Any value |
| `@slot name - text` | A slot a layout offers (Swift Liquid extension, for the layouts profile) |
| `@part name - text` | A part the template produces (Swift Liquid extension, for the parts profile; 4.3) |
| `@description`, free text | The summary |
| `@example` | A usage example |

Only the first `doc` block counts; other annotations are kept as written.

## Library

```swift
let engine = LiquidEngine()
let contract = try engine.inspectContract(template)          // nil without a doc block
let schema = try contract?.jsonSchema(namedTypes: ["post": postSchema])
let findings = try engine.checkContract(template, in: LiquidContractEnvironment(
    namedTypes: ["post": postSchema], globals: ["site"], partials: partialSources))
```

`LiquidContractFinding.Rule` is an open set of identifiers; later releases may add rules.
Each rule below has its own report code, `liquid.` followed by the rule, such as
`liquid.contract.missing_argument` (`LiquidDiagnosticCode.contractMissingArgument`).
`finding.issue` returns a finding as a `LiquidIssue` in the `inspection` phase with its
exact range, to list it beside render diagnostics; read the severity from the finding.

| Rule | Severity | Finds |
| --- | --- | --- |
| `contract.malformed_parameter` | error | an `@param`, `@slot` or `@part` line that cannot be read |
| `contract.duplicate_parameter` | error | a parameter, slot or part declared twice |
| `contract.invalid_type` | error / warning | `T[][]`; a named type without schema (warning) |
| `contract.invalid_default` | error | a default that does not match its type |
| `contract.duplicate_doc` | warning | a second `doc` block |
| `contract.unused_parameter` | warning | a parameter never read (skipped when the template uses `include`) |
| `contract.undeclared_input` | warning | an input read without `@param` that is not global |
| `contract.unknown_field` | error / warning | a field the schema lacks; warning when the schema does not set `additionalProperties: false` |
| `contract.type_misuse` | warning | a field read on a scalar, a loop over a scalar |
| `contract.missing_argument` | error | a `render` or `embed` call without a required argument |
| `contract.unrecognized_argument` | error | a `render`, `layout` or `embed` argument the template does not declare |
| `contract.argument_type` | error | a literal or typed value that does not match the declared type |
| `contract.duplicate_argument` | error | an argument passed twice |
| `contract.unknown_slot` | warning | a `layout` or `embed` block the called template does not declare with `@slot` (4.3) |
| `contract.undeclared_part` | warning | a `part` the template does not declare with `@part` (4.3) |
| `contract.unused_part` | warning | an `@part` the template never produces (4.3) |

`layout` and `embed` arguments (layouts profile, 4.3) are checked like `render`
arguments against the called template's contract. A layout also sees the page's
variables, so its required parameters are not reported as missing; an `embed` is
isolated, so they are. Blocks a call fills are checked against `@slot` only when the
called template declares at least one slot; content outside named blocks is not
checked. Parts are checked only when the contract has `@part` lines. A declared part
counts as unused only when the template has no computed part names and calls no
partial, layout or embed that could produce it. Field-read inspection lists
`layout` and `embed` calls in `layoutCalls`, with their arguments and filled slots;
`partialCalls` keeps `render` and `include`.

Types flow through loops, plain `assign` and `render` arguments: in
`{% for p in posts %}{% render 'card', entry: p %}` the element type of `posts`
is checked against `entry`. Dynamic keys, values with filters, `include` calls and
partials with computed names are skipped rather than guessed. Schemas are compiled
and validated with Swift-JSON's `JSONSchema` product: an invalid schema is reported as
`contract.invalid_type`, defaults of named types and literal `render` arguments are
validated against their schema, and field reads follow `properties`, `required`,
`items`, `additionalProperties`, `$ref` and `allOf`/`anyOf`/`oneOf`. Anything the
checker cannot follow counts as unknown and is not reported.

## CLI

```sh
liquid inspect contract card.liquid [--format text|json|schema] [--contract-config FILE]
liquid check page.liquid [--partials DIR] [--contract-config FILE] [--strict] [--format text|json] [--output FILE]
```

`check` prints `file:line:column: severity: message [rule]` and exits with 9 when
any finding is an error (`--strict` turns warnings into errors). With `--output`
it writes a short report only when the check passes, so a build system reruns a
failing check. The configuration file holds paths relative to itself:

```json
{"types": {"post": "schemas/post.json"}, "globals": ["site"], "partials": "Templates/snippets", "strict": false}
```

## Build plugin

The `LiquidContractCheck` build-tool plugin runs `liquid check` on every `.liquid`
file below a target directory, reading `liquid-contract.json` there when present.
Errors fail the build and show at the template line in Xcode and SwiftPM; each
template is its own build step and reruns only when a template, the configuration
or a schema changes.

```swift
.target(name: "Site", dependencies: [.product(name: "Liquid", package: "Swift-Liquid")],
        exclude: ["liquid-contract.json", "schemas"], resources: [.copy("Templates")],
        plugins: [.plugin(name: "LiquidContractCheck", package: "Swift-Liquid")])
```

The plugin builds the `liquid` program for the host and adds no packages to the graph.
