# CLI reference

Build with `swift build -c release --product liquid` from a checkout. To run the
binary directly, add the directory reported by SwiftPM to your shell's PATH:

```sh
export PATH="$(swift build -c release --show-bin-path):$PATH"
liquid --version
```

Alternatively use `swift run -c release liquid --help`. The published 3.0.0
source embeds `Swift-Liquid 3.0.0`. Verify the tag and source revision when
reproducing a release; an embedded version alone is not proof of publication.
A source build without a release identity reports `Swift-Liquid development`.
Help is available at the root and on each canonical command.

| Command | Purpose |
| --- | --- |
| `liquid render TEMPLATE` | Render a UTF-8 template |
| `liquid validate TEMPLATE` | Parse the template without rendering |
| `liquid inspect template TEMPLATE` | Inspect the template AST |
| `liquid inspect dependencies TEMPLATE` | Inspect an explicit partial bundle |
| `liquid inspect contract TEMPLATE` | Show the `{% doc %}` contract as text, JSON or JSON Schema |
| `liquid check TEMPLATE` | Check a template and its `render` calls against `{% doc %}` contracts |
| `liquid analyze TEMPLATE [--dependencies]` | Compatibility forms of the inspection commands |

A template path of `-` reads stdin. At most one input role may read stdin. Use `--` before a positional filename beginning with `-`.

```sh
printf 'Hello, {{ name | escape }}!' > greeting.liquid
printf '{"name":"Ada"}' > context.json
mkdir -p partials
liquid render greeting.liquid --data context.json
liquid validate greeting.liquid --syntax-mode strict
liquid inspect template greeting.liquid --format json
liquid inspect dependencies greeting.liquid --partials ./partials --format json
```

All commands accept `--syntax-mode lax|strict|strict2` and `--diagnostics text|json`; defaults are lax and text. Render also accepts `--data PATH`, `--data-pointer POINTER`, `--partials DIR`, `--output PATH`, `--metrics PATH` and `--strict-filters`. Inspection accepts `--format text|json`, defaulting to text; dependency inspection also accepts `--partials DIR`. The `analyze` forms preserve the existing schema-1 output. Missing, dynamic and cyclic dependencies are findings and exit successfully. `check` and `inspect contract` are described in [typed templates](TypedTemplates.md).

### Extension profiles and parts

From 4.3, `render`, `validate`, `check`, `inspect template` and `inspect contract`
accept `--profile layouts`, `--profile parts` or `--profile layouts,parts` and parse the
template and its partials with those opt-in profiles ([layouts and slots](Layouts.md),
[structured rendering](Parts.md)). Without `--profile`, templates use the standard
profile as before. Dependency inspection does not take a profile.

`render --parts` prints the parts the render produced as a JSON array instead of the
output, to stdout or `--output`, and adds the `parts` profile when `--profile` does not
name it. Each element has `name`, `attributes`, `text` and, for a nested part,
`parent` (the index of the enclosing part), in output order:

```sh
liquid render mail.liquid --data mail.json --parts
# [{"attributes": {}, "name": "subject", "text": "Welcome, Ada"}, …]
```

`--data` must hold a JSON object of at most 8 MiB, read with Swift-JSON's balanced limits. Integers must fit `Int64`; decimals become the nearest finite `Double`. `--data-pointer` selects the context object inside it by JSON Pointer (RFC 6901), for example `--data-pointer /site`; it requires `--data`. Input errors name the file (`<stdin>` for `-`) and give the byte, line and column, or the JSON Pointer of the offending value. JSON documents on stdout and in metrics files are indented by two spaces in Swift-JSON's style (`"key": value`, `{}`); compact JSON is unchanged from 3.0.

Rendering writes only rendered bytes to stdout or atomically replaces `--output` after a successful complete render. Input and output roles may not alias by resolved path or existing file identity, including partials and metrics. If volume case-sensitivity metadata is unavailable, distinct existing file identities or an existing entry and a definitely absent case-variant entry can establish separation; unresolved case-equivalent destinations remain conservatively rejected. The CLI checks at preflight and again before delivery, but concurrent filesystem changes can race those checks; this is not race-free confinement. The metrics file is written independently after output, so a late metrics failure can follow delivered output. Metrics schema 1 excludes CLI read and parse time, and parsed-root calls report a null parse duration.

Partial discovery is explicit and recursive. It skips hidden entries and symbolic links, checks containment before reading, and surfaces discovery errors. Render retains eager parsed-partial dictionary behavior; dependency inspection retains its own source dictionary and limits. A diagnostic partial name preserves the exact UTF-8 bytes of the name supplied by that existing directory loader; filesystem and Foundation path spelling may differ by platform. The library itself performs no implicit filesystem access.

With `--diagnostics json`, stderr receives one schema-1 `liquid.diagnostics` JSON document and a newline, including an empty diagnostics array on success. Stdout remains reserved for the command result. JSON is capped at 65,536 UTF-8 bytes including its newline; overflow produces a fixed `cli.diagnostics_overflow` diagnostic while retaining the original exit category. Messages may contain application-provided text and are not guaranteed sanitized. Only verified original-source information is projected; unavailable byte extents remain unavailable.

| Exit | Meaning |
| --- | --- |
| 0 | Success, including dependency findings |
| 2 | Invalid invocation, stdin conflict or protected destination alias |
| 3 | Input, encoding or invalid admitted data |
| 4 | Liquid syntax failure |
| 5 | Liquid rendering failure |
| 6 | Resource exhaustion |
| 7 | Output or auxiliary filesystem failure |
| 8 | Application-observed cancellation |
| 9 | `liquid check` found contract errors |
| 70 | Internal or unexpected failure |

Signal termination remains an operating-system signal event. The CLI has no recovery or fail-on-finding switch. See [the CLI migration guide](CLI-Migration-3.0.md), [inspection](Inspection.md) and [metrics](Metrics.md).

## Finished programs

Releases can carry the program for people without Swift, as
`swift-liquid-VERSION-SYSTEM.tar.gz` with a `.sha256` file. Unpack it and run
`bin/liquid`, or link that file into a directory on your path.

- macOS 15 or later on Apple silicon. Signed with a Developer ID and notarized by Apple.
- Linux on arm64 and x86_64 with glibc 2.34 or later, such as Ubuntu 22.04, Debian 12 and
  RHEL 9. The Swift runtime is linked in.

`python3 Scripts/package_cli.py` builds the archive for the current machine. The
`CLI programs` workflow builds all three and runs each on systems without Swift.

## Release identity

The checked-in `Sources/LiquidCLI/CLIReleaseIdentity.swift` contains the build's release identity. A nil value produces `development` without consulting Git, the network or environment variables at runtime. Release preparation can run `Scripts/cli_release_identity.py prepare --version VERSION --notes Documentation/Releases/VERSION.md` in its release source, then build from that exact source. The tool requires the supplied version to appear in the release-notes heading. After building, `Scripts/cli_release_identity.py verify --version VERSION --notes Documentation/Releases/VERSION.md --binary PATH` checks the source, notes and executable together. The prepared source must be retained with the release evidence; running the tool does not tag or publish a release.
