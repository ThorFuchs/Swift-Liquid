# Layouts and slots

`LiquidExtensionProfile.layouts` (ADR 0005, issue #102) adds layout inheritance and slots
as an opt-in profile. Templates parsed without it reject the tags as unknown, so
`.standard` templates parse and render exactly as before. The open-source Shopify core
has no such tags; the syntax follows [LiquidJS](https://liquidjs.com/tags/layout.html)
(`layout`, `block`, `block.super`) and Twig (`embed`).

```swift
let profile = try LiquidExtensionProfile.combining([.layouts, LiquidJekyll.makeProfile()]) // or just .layouts
let base = try LiquidTemplate(baseSource, extensionProfile: profile)
let page = try LiquidTemplate(pageSource, extensionProfile: profile)
let html = try await LiquidEngine().render(page, context: context, templates: ["base": base])
```

Layouts and embedded partials are ordinary partials: template sources, registries,
`LiquidDirectorySource`, the template cache and `renderReport` work unchanged. Parse
them with a profile that contains `layouts`.

## Layouts

Layout `base`:

```liquid
<title>{% block title %}My site{% endblock %}</title>
<body class="{{ section }}">{% block %}{% endblock %}</body>
<footer>{% block footer %}© 2026{% endblock %}</footer>
```

Page:

```liquid
{% layout 'base', section: 'blog' %}
{% assign title = page.title %}
{% block title %}{{ title }} · {{ block.super }}{% endblock %}
<h1>{{ title }}</h1>
```

- `{% layout 'name' %}` or `{% layout 'name', key: value %}` names the layout. At most
  one per template, as a top-level tag (not inside `{% liquid %}`), before the first
  block. The name may be an expression; inspection then reports a dynamic partial.
- The page's named top-level blocks replace the layout's blocks of the same name.
  Everything else renders first, in order, so its `assign`s and `capture`s take effect,
  and its output fills the layout's anonymous `{% block %}`. Without an anonymous block
  in the layout, that output is dropped.
- The layout renders in the page's scope, like `include`, with the arguments on top.
  The arguments are not visible to the page itself.
- A layout may have its own layout. The page's blocks come first, then the middle
  layout's, then the base layout's own content.

## Blocks

- `{% block name %}default{% endblock %}` marks a replaceable region; without a
  replacement it renders its default. `{% block %}` without a name is the anonymous
  block (the default slot).
- A name is an identifier and appears at most once per template; blocks may nest. A
  quoted name such as `{% block 'name' %}` is a syntax error (Shopify themes use that
  form for their own theme blocks, which this package does not implement).
- In a page with a layout and in an `embed` body, blocks that replace others must be at
  the top level, not inside `if`, `for` or another tag.
- Inside a replacement, `{{ block.super }}` renders the content it replaces. Elsewhere
  `block` is an ordinary variable.
- Partials rendered with `render` or `include` render their blocks' defaults; a partial
  with a `layout` tag renders through its layout there too.

## Slots with embed

Partial `card`:

```liquid
<div class="card">
  <h2>{% block header %}{{ title }}{% endblock %}</h2>
  {% block %}{% endblock %}
  {% block footer %}{% endblock %}
</div>
```

Caller:

```liquid
{% embed 'card', title: product.title %}
  <p>{{ product.description }}</p>
  {% block footer %}<a href="{{ product.url }}">View</a>{% endblock %}
{% endembed %}
```

- The partial renders like `render`: it sees only its arguments.
- Named top-level blocks of the body fill the partial's blocks; everything else fills its
  anonymous block. Slot content renders in the caller's scope, so `product` works there.
- Embeds nest, and different embeds may fill blocks of the same name.

## Guarantees

- Layout and embed levels count toward the rendering depth limit, so a layout cycle fails
  with a limit error; output is charged to the render budget, and cancellation is checked
  at every layout, embed and block step.
- The tags parse like other block tags in lax, strict and strict2, also inside
  `{% liquid %}` (except `layout`).
- Rendering stays on the synchronous fast path unless something else needs the
  asynchronous one; unlike application tags, the `layouts` tags never force it.
- Inspection lists layout and embed names in `literalPartialNames` and reports
  `layoutName` and `blockNames`; the tags are not listed as `customTagNames`. Dependency
  reports therefore include layout edges.
- With output origins, slot content and block replacements are rendered with the
  template stack of the template that wrote them.

## Not included

Scoped slots (data from the partial into slot content), required blocks,
`{% layout none %}`, and Jekyll's front-matter layouts (`layout: default` with
`{{ content }}`), which stay with the host as ADR 0002 decision 7 says. Slots can be
declared in a `{% doc %}` block as `@slot name - description` (`@slot default` for the
anonymous block); checking them belongs to typed templates (#110).
