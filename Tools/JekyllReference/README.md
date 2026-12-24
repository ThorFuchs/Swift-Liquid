# Jekyll reference lane

Pinned Ruby environments that render the Jekyll profile's case catalog
([ADR-0002](../../Documentation/Architecture/Decisions/ADR-0002-Jekyll-Compatibility-Profile.md),
work package WP10). The outputs are the fixtures in
[`Tests/LiquidJekyllTests/Fixtures`](../../Tests/LiquidJekyllTests/Fixtures).

| File | Purpose |
| --- | --- |
| `jekyll-4.4.1.gemfile` (+ `.lock`) | Jekyll 4.4.1: reference for tags and filters |
| `github-pages-233.gemfile` (+ `.lock`) | pages-gem 233 (Jekyll 3.10.0, commonmarker 0.23.12): `markdownify` reference and GitHub Pages delta |
| `Cases.json` | The case catalog: template, `page` fields, extra top-level `data` |
| `site/` | The site every case runs in: includes, posts, pages, data |
| `generate.rb` | Renders the catalog in one environment and writes a fixture file |
| `markdown/` | cmark-gfm's `spec.txt` and `extensions.txt` (CC BY-SA 4.0), the Markdown inputs |
| `generate_markdown.rb` | Renders those 702 examples through `CommonMarkGhPages` and lists the language names Rouge resolves |

## Run

Ruby 3.3 and Bundler are required. Gems are installed outside the repository:

```sh
python3 Scripts/ci.py --lane jekyll-reference --bundle-path ~/.cache/liquid-jekyll-bundle
```

The lane regenerates the three fixture files and the manifest
(`JekyllReference.json`) and fails unless they match the committed bytes. After
changing the catalog, the site or a lockfile, regenerate them:

```sh
python3 Scripts/check_jekyll_reference.py --bundle-path ~/.cache/liquid-jekyll-bundle --write
```

## Rules

- A case that raises in the reference is recorded with its error class and the first
  line of its message; it is an expected error, not a pass.
- Cases whose outcome differs between the two environments are listed in the
  manifest's `githubPagesDelta`. The profile follows Jekyll 4.4.1 unless ADR-0002 says
  otherwise (`markdownify` follows `github-pages-233`).
- Paths of the local site are replaced by `<site>` in error messages, so the fixtures
  do not depend on the checkout location.
