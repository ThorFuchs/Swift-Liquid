# Typed templates

Read the input contract of a template's `{% doc %}` block, check templates and
`render` calls against it and export it as JSON Schema.

## Overview

A template declares its inputs in its first `{% doc %}` block with Shopify LiquidDoc
syntax: `@param {type} name - description`, `[name]` for optional inputs and, as a
Swift Liquid extension, `[name=literal]` for a default and `@slot name` for layout
slots. ``LiquidEngine/inspectContract(_:)`` returns the declaration as a
``LiquidTemplateContract``; ``LiquidTemplateContract/jsonSchema(namedTypes:)`` exports
it as a Draft 2020-12 schema.

``LiquidEngine/checkContract(_:in:)`` checks the template against its own contract
and its `render` calls against the contracts of the partials in the
``LiquidContractEnvironment``. Named types such as `{post}` are mapped to JSON Schemas
by the host, so a field read like `entry.titel` is reported when the schema has no
such field. Schemas are compiled and validated with Swift-JSON's `JSONSchema` product,
which also checks named-type defaults and literal `render` arguments. Each ``LiquidContractFinding`` names its rule, severity and source range.

The check is syntactic and opt-in: parsing and rendering never read the contract.
The `liquid check` command and the `LiquidContractCheck` build-tool plugin run the
same check from the command line and at build time.
