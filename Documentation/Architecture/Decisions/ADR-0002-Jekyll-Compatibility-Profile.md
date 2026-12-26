# ADR 0002: Jekyll compatibility profile as a second library product

- Status: accepted by the maintainer on 2026-12-13. Decision D10 (maintainer, 2026-12-14)
  moves the release target from 4.0.0 to 4.1: `LiquidJekyll` is an additive product, and
  4.0.0 ships the JSON and `Int64` changes without it. Where this record says "4.0" for
  the profile, read "4.1".
- Builds on: [ADR 0001](ADR-0001-Swift-JSON-Core-Dependency.md)
- Supersedes: the "separate Swift-Liquid-Jekyll companion" preference in
  [PORTABLE-LIQUID-SCOPE.md](../../ControlTower/PORTABLE-LIQUID-SCOPE.md), and the
  exclusion of Jekyll in the 3.0 public-surface decisions. This is the explicit scope
  decision that AGENTS.md requires for an extension.
- Changes the contributor invariants "one public library product" and the
  dependency allow-list of ADR 0001.

## Amendments

**2026-12-23 (maintainer decisions), recorded on 2026-12-24.**

- **Package trait.** `LiquidJekyll` stays in this repository and is gated by a package
  trait, `Jekyll`, that is off by default. The Swift-GFM and Swift-Highlight package
  dependencies and the `LiquidJekyll` target's product dependencies use
  `condition: .when(traits: ["Jekyll"])`. A consumer of `Liquid` alone does not resolve
  Swift-GFM or Swift-Highlight, so its `Package.resolved` and its Swift-JSON major
  (1 or 2) are unchanged. This replaces the "consumers never compile" guarantee of
  decision 2 with the stronger "consumers never resolve".
- **Public extension API.** Decision 1 is amended by [ADR 0004](ADR-0004-Public-Extension-API.md):
  `LiquidJekyll` uses the public 4.1 extension API, not `package` hooks. The profile ships
  in 4.2.

**2026-12-25 (maintainer decision).** The profile was ready before the 4.1.0 tag, so it
ships in 4.1 after all, together with the extension API it builds on. Read "4.1" where
the amendments above or the work packages say "4.2" for `LiquidJekyll`.
- **Shared building blocks live upstream.** The header-ID rule is Swift-GFM's
  `MarkdownHeadingIDStyle.commonMarkGhPages` and the scope → Rouge class table is
  Swift-Highlight's `HighlightClassScheme.rouge`, so Markdown consumers can use them
  without Liquid. `LiquidJekyll` exposes neither as its own API; it pins the Jekyll
  reference with fixtures. This needs Swift-GFM and Swift-Highlight releases that contain
  them. Swift-Highlight 1.15.1 already admits Swift-JSON 2.

**2026-12-24: reference lane facts (WP10).** The lane in `Tools/JekyllReference`
(`Scripts/ci.py --lane jekyll-reference`) renders 172 cases in two locked Ruby
environments; the fixtures are in `Tests/LiquidJekyllTests/Fixtures`:

| Environment | Jekyll | Liquid | Rouge | Markdown |
| --- | --- | --- | --- | --- |
| `jekyll-4.4.1` (tags and filters) | 4.4.1 | 4.0.4 | 4.7.0 | kramdown 2.6.1 |
| `github-pages-233` (`markdownify`, GitHub Pages delta) | 3.10.0 | 4.0.4 | 3.30.0 | commonmarker 0.23.12 |

- jekyll-commonmark-ghpages 0.5.1 requires Jekyll 3, so the `markdownify` reference of
  decision 5 comes from the `github-pages-233` environment with the configuration pages-gem
  applies for `markdown: GFM`: extensions `table`, `strikethrough`, `autolink`,
  `tagfilter` and options `unsafe`, `footnotes`.
- commonmarker 0.23.12 wraps cmark-gfm, but `CommonMarkGhPages` writes HTML with
  commonmarker's Ruby `HtmlRenderer`, not cmark-gfm's C renderer. `LiquidJekyll` therefore
  writes HTML from the Swift-GFM syntax tree and matches that renderer, including its
  quirks: header IDs come from the rendered inner HTML (`&amp;` gives `amp`), and a code
  block without a known Rouge lexer has no newline after `</pre>`.
- Under `CommonMarkGhPages`, `{% highlight %}` output has its newlines replaced by
  `<br data-jekyll-commonmark-ghpages>`, which only a later Markdown conversion turns back
  into newlines. The profile follows Jekyll 4.4.1 here; the fixtures record the delta.
- Jekyll 3.10 lacks `find`, `find_exp` and the `number_of_words` modes, and its
  `where_exp` does not accept `and`/`or`. These are recorded in the manifest's
  `githubPagesDelta`, not counted as profile failures.

## Context

Jekyll sites, including GitHub Pages, use Liquid with tags and filters that Jekyll
adds. Swift-Liquid 3.0 targets open-source Shopify Liquid 5.14 and rejects custom tags.
Its public filter API cannot override a standard filter name. Jekyll needs both:

- It adds tags with their own syntax: `include` with `key=value` parameters,
  `include_relative`, `link`, `post_url` and `highlight`.
- It redefines standard filters with its own semantics, such as `where`, `sort` and
  `find`.

A host therefore cannot build Jekyll support on the public API.

The reference facts below were read from the upstream sources on 2026-12-13:

- **Jekyll 4.4.1** requires `liquid ~> 4.0`. It registers the tags `include`,
  `include_relative`, `link`, `post_url` and `highlight`. `Jekyll::Filters` defines:
  - `markdownify`, `smartify`, `sassify`, `scssify`
  - `slugify`, `xml_escape`, `cgi_escape`, `uri_escape`
  - `normalize_whitespace`, `number_of_words`, `array_to_sentence_string`, `jsonify`
  - `where`, `where_exp`, `find`, `find_exp`, `group_by`, `group_by_exp`, `sort`
  - `pop`, `push`, `shift`, `unshift`, `sample`, `inspect`, `to_integer`
  - `date_to_string`, `date_to_long_string`, `date_to_xmlschema`, `date_to_rfc822`
  - `absolute_url`, `relative_url`
- **GitHub Pages** (pages-gem) pins Jekyll 3.10.0, Liquid 4.0.4, kramdown 2.4.0 with
  `input: GFM`, Rouge 3.30.0 and jekyll-commonmark-ghpages 0.5.1. Its default Markdown
  processor is kramdown. `markdown: GFM` is mapped to `CommonMarkGhPages`.
- **`CommonMarkGhPages`** renders with commonmarker. It adds two things to the
  cmark-gfm HTML renderer:
  - kramdown-style header IDs, made by stripping leading non-letters, keeping
    `[a-zA-Z0-9 -]`, mapping spaces to `-`, lowercasing, and disambiguating with `-N`;
  - Rouge highlighting in the `language-X highlighter-rouge` wrapper. It falls back
    to plain `<pre><code class="language-X">` when Rouge has no lexer.

Three first-party packages were evaluated:

- **Swift-GFM 1.3.0** vendors unmodified cmark-gfm `0.29.0.gfm.13`.
  - It provides a read-only `Sendable` Swift AST and has no dependencies.
  - Its C symbols are namespaced.
  - It sets no OS minimum, and it builds for Linux and WASI.
- **Swift-Highlight 1.5.1** is a highlight.js 11.11.1 port with 75 registered languages
  and token output.
  - Its core product `SwiftHighlight` uses only Foundation and Synchronization.
  - It requires macOS 15 and iOS 18, and it has Linux CI.
- **Swift-MD 2.x** is not used. Its HTML writer emits its own XHTML dialect, not
  cmark-gfm HTML. Raw HTML in it can only be escaped or omitted, never passed through.
  Its math, diagram and highlighting hooks are callbacks supplied by the host, so it
  adds a layer without adding Jekyll fidelity.

## Decision

1. **Second library product.** The package ships two library products from one
   repository: `Liquid` (the core) and `LiquidJekyll`. It still ships one executable,
   `liquid`.
   - The core gains only `package`-access hooks: profile-aware tag parsing, filter
     resolution that a profile can override, and include resolution.
   - It gains no public custom-tag API.
2. **Dependency allow-list from 4.0:**

   | Package | Product | Used by |
   | --- | --- | --- |
   | Swift-JSON | `JSON` | `Liquid`, `LiquidCLI`, `LiquidJekyll` |
   | Swift-GFM | `SwiftGFM` | `LiquidJekyll` only |
   | Swift-Highlight | `SwiftHighlight` | `LiquidJekyll` only |

   Any other product or package, including `SwiftHighlightHTML`, needs a new decision.
   Consumers of `Liquid` alone never compile cmark-gfm or the highlighting grammars.
3. **Reference.** Jekyll 4.4.1 is the behavioral reference for tags and filters. A
   pinned reference lane produces the fixtures. Differences from GitHub Pages
   (Jekyll 3.10.0) are recorded as fixtures and documented, never assumed.
4. **Core semantics.** The profile is Jekyll's tags and filters over Swift-Liquid's
   Shopify Liquid 5.14 core. It is not Liquid 4 emulation. Divergences caused by
   Liquid 4 versus 5 are listed in the profile documentation.
5. **`markdownify` contract.** The output equals `CommonMarkGhPages` under a documented
   configuration: cmark-gfm HTML via Swift-GFM, header IDs generated from the AST with
   the algorithm above, and highlighted fenced code via Swift-Highlight.
   - No equivalence with kramdown (Jekyll's and GitHub Pages' default) is claimed.
   - No token identity with Rouge is claimed.
6. **Highlight markup.** Highlighted code uses the Rouge wrapper markup. Token spans
   use Rouge/Pygments short classes (`k`, `s2`, `nf`, …) through a documented mapping
   from highlight.js scopes, so the Rouge stylesheets of existing Jekyll themes apply.
   - The claim is stylesheet compatibility, not token identity.
   - Rouge knows about 200 lexers and Swift-Highlight 75. For languages Swift-Highlight
     does not know, the output falls back to plain `<pre><code class="language-X">`,
     exactly like `CommonMarkGhPages` without a lexer.
7. **No Jekyll runtime.** (Template-level layouts and slots exist since ADR 0005 as the
   separate `layouts` profile, which combines with `jekyll`; front-matter layouts stay
   out of scope.) Front matter, layouts, collections, the site build,
   permalinks and plugins are out of scope. The host supplies `site`, `page` and
   similar data as the JSON context of ADR 0001, and supplies include sources and a
   site index through the template registry and resolver.

## Scope of the 4.0 profile

**Stage 1 (4.0):**

- Tags:
  - `include`, in Jekyll syntax, with `include.*` parameters and dynamic file names
  - `include_relative`
  - `link` and `post_url`, resolved through a site index the host supplies
  - `highlight`, including `linenos`
- Filters:
  - `markdownify`, `jsonify` (via Swift-JSON)
  - `xml_escape`, `cgi_escape`, `uri_escape`
  - `slugify`, with Jekyll's modes. The `latin` mode is limited to what can be
    transliterated without I18n data; any limitation is documented.
  - `normalize_whitespace`, `number_of_words`, `array_to_sentence_string`
  - `where`, `where_exp`, `find`, `find_exp`, `group_by`, `group_by_exp` and `sort`,
    with Jekyll semantics inside the profile
  - `push`, `pop`, `shift`, `unshift`, `inspect`, `to_integer`
  - `date_to_string`, `date_to_long_string`, `date_to_xmlschema`, `date_to_rfc822`
  - `absolute_url` and `relative_url`, with `site.url` and `site.baseurl` from the
    context

**Stage 2 (4.x, separate decisions):**

- `smartify`: kramdown SmartyPants, which cmark's smart punctuation does not match.
- `sample`: random, so it needs an explicit seed contract.

**Out of scope:**

- `sassify` and `scssify`
- `gist`, which needs the network
- `seo` and `feed_meta`, plugins that need the whole site model
- `include_cached`
- arbitrary Ruby objects

## Consequences

- `AGENTS.md`, `CONTRIBUTING.md` and the qualification gates change from "one library
  product" to exactly `Liquid` and `LiquidJekyll`. `public_check` and
  `check_installation` enforce the product list and the dependency allow-list above,
  exactly.
- The unreachable non-standard `slugify` helper in the core renderer is removed; the
  Jekyll implementation lives in `LiquidJekyll`.
- Swift-Highlight should declare tvOS 18, watchOS 11 and visionOS 2 like Swift-JSON
  (cross-repository work). Swift-GFM declares no minimum, which is compatible.
- `LiquidExtensionProfile` is a public enum. Any Jekyll profile case, or a change that
  makes the type extensible, must land in 4.0 so that later additions do not break
  exhaustive switches. Resolved on 2026-12-16 (maintainer decision): 4.0.0 makes
  `LiquidExtensionProfile` a struct with static profile values, so the Jekyll profile is
  an addition.
- Licensing:
  - Jekyll is MIT. Behavior ported from it, such as the header-ID algorithm and the
    filter semantics, is recorded in `ExtractionManifest.json` with its notice.
  - Swift-GFM and Swift-Highlight carry their own third-party notices (cmark-gfm,
    highlight.js and HighlightKit). The release archive must include them.
- The reference lane needs Ruby with pinned gems (Jekyll 4.4.1, and for the
  GitHub Pages delta, pages-gem). It stays outside the default PR lanes, like the
  existing reference lane, and its outputs are checksummed fixtures.
- Which commonmarker version a GitHub Pages build resolves must be checked in the
  reference lane. The 0.23.x line wraps cmark-gfm; 1.0 and later wrap comrak, which
  would change the `markdownify` reference.

## Required evidence for 4.0

- For every Stage 1 tag and filter: reference fixtures from Jekyll 4.4.1, including
  error and edge cases. Fixtures are never counted as passes when excluded or missing.
- For `markdownify`: the cmark-gfm upstream fixtures through `LiquidJekyll`, plus
  header-ID cases (duplicates, leading digits, non-ASCII, empty headings).
- A published table that maps highlight.js scopes to Rouge classes, with tests.
- An installation lane proof that a consumer of `Liquid` alone does not build
  `GitHubCMark` or `SwiftHighlight`.

## Implementation plan

The work packages for this decision are WP9 to WP13 in
[Swift-Liquid-4.0-Work-Packages.md](Swift-Liquid-4.0-Work-Packages.md).
