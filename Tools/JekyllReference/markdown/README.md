# Markdown inputs

`spec.txt` and `extensions.txt` are unmodified copies of `test/spec.txt` and
`test/extensions.txt` from GitHub cmark-gfm at
[27d942c](https://github.com/github/cmark-gfm/tree/27d942c8b0a62d192f616e5bf3578f4b6a89e180/test),
the revision Swift-GFM vendors. They are licensed under CC BY-SA 4.0; see
[LICENSE](LICENSE). `generate_markdown.rb` renders their examples through
GitHub Pages' `CommonMarkGhPages` converter to produce the `markdownify`
fixtures. Only the Markdown inputs are used; the expected HTML in these files is
cmark-gfm's C renderer and is not the `markdownify` reference.

| File | SHA-256 |
| --- | --- |
| `spec.txt` | `7d8e5814befec287ac116786d81ff14e0adc9b13295b4494649e995408fd871c` |
| `extensions.txt` | `a2a45e98be9fca95f564f927265a0f63beea6cae5369d1cf4bde44caa51b2a3a` |
