# Documentation qualification

Swift source comments define the public API reference. A native Swift 6.4 symbol
graph and DocC catalog provide the reference and guides; Python tooling uses only
the standard library. The root package needs no documentation plugin or dependency.

## Build and preview

Run the documentation lane from the repository root:

```sh
python3 -B Scripts/ci.py --lane docs
```

| Output under `Artifacts/docs` | Purpose |
| --- | --- |
| `symbols/Liquid.symbols.json` | Fresh public graph identified by the current Swift invocation |
| `coverage.json` | Summaries and named-parameter coverage for authored declarations |
| `api-compatibility.json` | 4.0.0 baseline compatibility (additions remain allowed) and the reviewed diff against 3.0.0 |
| `readme-examples.log` | Exact README Swift fences compiled with their documented stdout |
| `Liquid.doccarchive` and `Liquid.doccarchive.tar.gz` | Native API reference and guides for offline use |
| `site` | Landing page, existing DocC routes and generated public build information |
| `site.json` | Route/asset checks, file hashes and source identity |
| `site.tar.gz` and `site-transport.json` | Complete site transport, exact names/bytes/modes and archive/manifest digests |
| `receipt.json` | Lane source inventory, toolchain, commands and results |

The graph must belong to the current checkout and contain authored Liquid
symbols. Coverage excludes compiler-synthesized declarations and extension
containers; it requires useful summaries and named parameters on every authored
public declaration, including Liquid's extensions of other modules' types (such as
`JSON.init(_:limits:)`). The pinned baseline `Documentation/PublicAPI-4.0.0.json`
contains 422 authored declarations. A removed or changed declaration fails; compatible
additions are allowed. Linux spells `Date` in precise identifiers through
FoundationEssentials; the catalog maps it to the Foundation spelling so the gate gives
the same answer on every platform.

The lane also compares the API with `Documentation/PublicAPI-3.0.0.json`, extracted
from the 3.0.0 tag. Every 3.0.0 declaration that 4.0 removes or changes must be listed
in `REVIEWED_BREAKS` in `Scripts/documentation_catalog.py`, with its exact replacement
and the approving decision; today these are the five `Int` to `Int64` changes of
ADR-0003. The generated [4.0 API diff](Releases/4.0-API-Diff.md) lists those breaks,
the deprecations and all additions, and the lane fails when it is stale. After a
deliberate public API change, rebuild the symbol graph and regenerate both files, then
update `BASELINE_SHA256`:

```sh
swift package dump-symbol-graph --minimum-access-level public
python3 -B Scripts/documentation_catalog.py --write-api-baseline .build/out/symbolgraph/Liquid.symbols.json --commit "$(git rev-parse HEAD)"
```

The 1.3.0 baseline stays in the repository as the earlier record. This source-level check supplements public
consumers and does not claim binary ABI compatibility across compiler versions.

To preview the site while preserving its production base path:

```sh
mkdir -p Artifacts/docs/preview
ln -sfn ../site Artifacts/docs/preview/Swift-Liquid
python3 -m http.server 8771 --directory Artifacts/docs/preview
```

Open `http://localhost:8771/Swift-Liquid/`. The preview alias is outside the site
and is excluded from deployment. Open `Liquid.doccarchive` in Xcode for offline
reference. All generated files stay outside Git.

## Keep examples and links honest

All eight runnable README Swift examples are committed as a separate public
consumer. The first two Swift fences are installation fragments; subsequent
fences are standalone programs within separate scopes. Their print statements
include expected stdout. After editing an example:

```sh
python3 -B Scripts/documentation_catalog.py --write-readme-examples
python3 -B Scripts/ci.py --lane docs
```

The lane compares the exact generated source, compiles and runs it, and checks
stdout against the README. Compilation alone cannot certify an example's output.
The feature consumers qualify the public integration contracts; see the native
lane for the full set of eight independent consumer packages.

DocC warnings are errors. Site qualification checks required guide/data routes,
client-rendered reference and navigator routes, local HTML links and assets,
project-base containment, symlinks and private-content
markers. It records file hashes. External websites are linked as authorities and
reviewed separately; the offline gate does not treat network availability as a
runtime conformance result. Negative tooling regressions ensure missing comments,
changed public declarations, empty graphs, stale examples and broken site assets
cannot silently pass.

Existing articles retain `/documentation/documentation/…` URLs. Swift 6.4's DocC
renderer treats their first component as an optional locale when loading the
navigator. The builder copies the unchanged compiler index to that requested
path and checks byte equality, preserving article URLs and generated JavaScript.

## Publication and provenance

GitHub Pages receives only the admitted site. Compiler graphs, command logs and
maintainer records are not website content. Deployment requires a separate
explicit main-only dispatch and a successful exact-main correctness run: six
matrix lanes, strict archive and the fail-closed summary. Pages/OIDC permissions
remain confined to the deployment job, which executes no checked-out source.
PRs compile and verify documentation without deploying it. Actions are pinned by
commit; release qualification remains a separate nine-lane obligation.

Raw DocC and site trees contain Swift declaration filenames with colons. They are
excluded from the general ZIP evidence artifact, whose uploader rejects those
characters. The docs producer packages the complete site in `site.tar.gz` without
renaming or rewriting generated files. `site-transport.json` binds its compressed
size/digest, exact `site.json` bytes and every file/directory mode; file rows retain
byte counts and hashes. Hidden files, empty directories and Unicode names survive.
Archive timestamps/owners are normalized for deterministic transport; original
filenames, bodies, permissions and embedded build provenance are preserved.

Both the clean archive lane and the read-only deployment admission validate the
envelope before using it. Validation rejects escaping, ambiguous, duplicate,
missing or extra paths, links/special files, changed modes/bodies, mismatched
manifests, oversized expansion and trailing payload. The strict archive also joins
the docs receipt/site to its exact clean source. Deployment additionally retains
the repository/run/latest-attempt/job/artifact digest and current-main checks;
packing a site never grants publication authority. Extraction creates one new
owned directory only after complete admission. The privileged Pages job still
receives only the admitted site, through its separate Pages tar artifact.

`build-info.json` identifies clean source, compiler and CI run. Dirty local builds
are marked as local previews and do not claim their HEAD commit represents the
modified source. The website tracks `main`; a release's compiled DocC archive
remains associated with that version's source and qualification evidence.
