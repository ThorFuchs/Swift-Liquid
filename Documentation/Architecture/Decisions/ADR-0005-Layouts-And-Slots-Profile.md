# ADR 0005: Layouts and slots profile

- Status: accepted by the maintainer on 2026-12-26. Target: 4.2. Additive.
- Issue: #102. Related: #110 (typed templates, `@slot` declarations), ADR 0002 decision 7,
  ADR 0004.
- This record is the explicit scope decision that AGENTS.md requires for extensions. It
  replaces the line in README.md and UpstreamFeatureReview.md that deferred inheritance
  and slots as a separate dialect decision. Macros stay outside the language contract.

## Context

Layout inheritance and slots are the most requested reuse features of other template
engines (Jinja, Twig, Leaf, LiquidJS). The open-source Shopify core has neither; the
maintainer decided on 2026-12-23 to offer them as an opt-in profile, independent of the
Jekyll profile, without changing the Shopify core.

The public tag API of ADR 0004 cannot express them: a partial only receives
`LiquidObject` values, not unrendered template parts; an inline tag cannot take over the
rest of its template; and inspection, dependency reports and limits must know layout
edges statically. Application tags also always force the asynchronous render path.

Shopify themes recently added their own `{% block 'name', p: v %}…{% endblock %}` tag
(theme blocks rendered from `blocks/`, body available as `{{ content }}`). It is not part
of the open-source core.

## Decision

1. A built-in profile `LiquidExtensionProfile.layouts` (component name `layouts`, now
   reserved) with three tags: `layout`, `block`, `embed`. It combines with other
   profiles; tag-name collisions throw as for any profile.
2. Syntax follows LiquidJS for `layout`/`block`, Django/python-liquid for
   `{{ block.super }}`, and Twig for `embed`. Block names are bare identifiers; a quoted
   name is a syntax error with a hint, so the Shopify theme form is never misread.
3. One concept: a block is a named region with default content. `layout` fills a layout's
   blocks from a page; `embed` fills a partial's blocks at the call site (slots). Content
   outside named blocks fills the anonymous block.
4. Scopes: a layout renders in the page's scope like `include`, arguments on top; an
   embedded partial is isolated like `render`; slot content renders in the caller's scope.
5. Implemented in the core: the tags reuse the custom-tag parse path with an internal
   marker, a post-assembly pass moves the page into its layout tag and checks placement
   and name rules, and the renderer resolves blocks through frames tied to the template
   stack depth. The synchronous renderer gets generated copies, so layouts do not force
   the asynchronous path.
6. Public API: `LiquidExtensionProfile.layouts`, `LiquidTemplateInspection.layoutName`
   and `.blockNames`. Layout and embed names also appear in `literalPartialNames`.
   Errors use the existing error types; new diagnostic codes wait for 5.0.
7. Not included: scoped slots, required blocks, `{% layout none %}`, Jekyll front-matter
   layouts (still the host's job per ADR 0002 decision 7). `jekyll` does not contain
   `layouts`; both can be combined.

## Consequences

- The README language-contract line now names macros only; Documentation/Layouts.md is
  the contract for the profile.
- Typed templates (#110) declare slots in `{% doc %}` as `@slot name - description` and
  will check `layout`/`embed` arguments like `render` arguments.
- Shared syntax is checked against LiquidJS 10.31.1 in `LayoutTests`.
