# LiquidJekyll

`LiquidJekyll` adds Jekyll's tags and filters to Swift-Liquid as an extension profile
([ADR 0002](Architecture/Decisions/ADR-0002-Jekyll-Compatibility-Profile.md)). It follows
Jekyll 4.4.1 over Swift-Liquid's Shopify Liquid 5.14 core; `markdownify` follows GitHub
Pages' `CommonMarkGhPages` converter. It is not a Jekyll runtime: front matter, layouts,
collections, permalinks and the site build stay with the host.

## Enable it

The product is behind the `Jekyll` package trait, so a package that uses only `Liquid`
never resolves Swift-GFM or Swift-Highlight:

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Liquid.git", from: "4.1.0", traits: ["Jekyll"])
```

```swift
.product(name: "LiquidJekyll", package: "swift-liquid")
```

## Render with the profile

```swift
import Liquid
import LiquidJekyll

let profile = try LiquidJekyll.makeProfile()
let template = try LiquidTemplate("{% include card.html title=page.title %}", extensionProfile: profile)
let includes = ["_includes/card.html": try LiquidTemplate("<h2>{{ include.title }}</h2>", extensionProfile: profile)]
let html = try await LiquidEngine().render(template, context: [
    "site": ["url": "https://example.com", "baseurl": "/blog"],
    "page": ["title": "Hello", "path": "index.md"],
], templates: includes)
```

Partials must use the same profile as the root template.

## What the host supplies

| Jekyll feature | Supplied as |
| --- | --- |
| `{% include file %}` | a template named `_includes/file` |
| `{% include_relative file %}` | a template named by its site path, relative to the directory of `page.path` |
| `{% link path %}` | `site.pages`, `site.documents`, `site.posts` or `site.static_files` items with `path` (relative to the site source) and `url` |
| `{% post_url name %}` | `site.posts` items with `path` (`_posts/2026-01-02-first.md`) and `url` |
| `relative_url`, `absolute_url`, `link`, `post_url` | `site.baseurl` and `site.url` |

## Tags and filters

- Tags: `include` (replaces the standard tag; parameters as `include.*`, shared scope like
  Jekyll), `include_relative`, `link`, `post_url`, `highlight` (with `linenos` and
  `mark_lines`).
- Filters: `markdownify`, `jsonify`, `xml_escape`, `cgi_escape`, `uri_escape`, `slugify`
  (all modes), `normalize_whitespace`, `number_of_words` (with `cjk` and `auto`),
  `array_to_sentence_string`, `where`, `where_exp`, `find`, `find_exp`, `group_by`,
  `group_by_exp`, `sort`, `push`, `pop`, `shift`, `unshift`, `inspect`, `to_integer`,
  `date_to_string`, `date_to_long_string`, `date_to_xmlschema`, `date_to_rfc822`,
  `relative_url`, `absolute_url`. `where`, `sort` and `find` replace the standard filters.

## Evidence

`Tools/JekyllReference` renders a 172-case catalog with Jekyll 4.4.1 and with GitHub
Pages (pages-gem 233). `swift test --traits Jekyll` (CI lane `jekyll`) compares the
profile with those fixtures: 168 cases match, and four are listed exclusions whose
templates rely on Liquid 4's lax parser; `JekyllFilterTests` checks the same filters
with inputs Liquid 5 accepts. All 702 cmark-gfm spec and extension examples match
GitHub Pages' `markdownify`.

## Differences from Jekyll

- **Liquid 5 core.** Templates are parsed by Swift-Liquid's Liquid 5.14 core, not
  Liquid 4. Templates that only Liquid 4's lax parser accepts, such as a `\"` inside a
  double-quoted string, are rejected.
- **Highlighting.** Code uses Rouge's markup and Rouge class names through
  Swift-Highlight's `HighlightClassScheme.rouge`, so Rouge stylesheets apply; token
  boundaries differ. Languages are recognized by Rouge 3.30's lexer names, as on GitHub
  Pages; a language Swift-Highlight has no grammar for keeps the markup without spans.
  `{% highlight %}` follows Jekyll 4.4.1, not the `<br data-jekyll-commonmark-ghpages>`
  form that GitHub Pages writes before its Markdown pass.
- **Dates.** Dates are read with the core `date` filter's Ruby-compatible parser and
  written in UTC; Jekyll writes them in the site's local time.
- **`group_by_exp`.** A group's `name` keeps the expression's value type (the number
  `30`), as `jsonify` shows in Jekyll; Liquid 4 would render it to a string first.
- **`link`.** The URL includes `site.baseurl`, as in Jekyll 4; Jekyll 3.10 (GitHub
  Pages) leaves it out.
- **Errors.** Failures carry Jekyll's message, except a missing include, which names the
  template instead of the site directory.
- **`slugify: "latin"`.** Uses the i18n gem's default transliteration table; custom
  transliteration rules of a Jekyll site are not applied.
- Not included: `smartify`, `sample`, `sassify`, `scssify`, `include_cached` and plugins.
