# Documentation qualification

Swift source comments define the public API reference. A native Swift 6.4 symbol
graph and DocC catalog provide the reference and guides; Python tooling uses only
the standard library. The root package needs no documentation plugin or dependency.

CI builds candidate documentation in the same pinned Linux Swift image as
release documentation. The `Swift 6.4 / docs` check supplies `liquid-docs` to
the clean archive job. The aggregate gate also requires the independent macOS
and iOS builds on Xcode.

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
| `gallery.json` | Every gallery example and CLI command with its observed output |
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

Open `http://localhost:8771/Swift-Liquid/`. A downloaded `site.tar.gz` (from the
`liquid-docs` or `liquid-linux-release-docs` artifact of a pull request) is served the
same way after `mkdir -p /tmp/preview && tar -xzf site.tar.gz -C /tmp/preview && mv /tmp/preview/site /tmp/preview/Swift-Liquid`
and `python3 -m http.server 8771 --directory /tmp/preview`. The preview alias is outside the site
and is excluded from deployment. Open `Liquid.doccarchive` in Xcode for offline
reference. All generated files stay outside Git.

## The site

The landing page follows the design of
[Swift Math Engine's documentation site](https://thorfuchs.github.io/Swift-Math-Engine/)
(templates and styles adapted from its `Docs/Site`, Apache-2.0). Its parts:

| Path | Content |
| --- | --- |
| `Documentation/Site/index.html` | Page template: `{{value}}` placeholders and `<!-- if:flag -->` blocks; an unknown value fails the build |
| `Documentation/Site/site.css`, `site.js`, `favicon.svg` | Styles, menu/copy/tab script, icon; published under `assets/site/` |
| `Documentation/Site/docc-header.html`, `theme-settings.json` | The bar above every DocC page (back to the landing page, documented version) and the colours merged into DocC's theme |
| `Documentation/Site/site.json` | Gallery examples, CLI commands, guide cards, files copied from the tooling and from the documented source |
| `Examples/SiteGallery` | The gallery as a Swift package: one executable, one folder of templates and JSON per example, and `Expected/` |

The page shows example files, Swift code and outputs as text; everything is
HTML-escaped by the builder. The Swift code on the page is cut from
`Examples/SiteGallery/Sources/LiquidSiteGallery/main.swift` between
`// site:begin NAME` and `// site:end NAME`; the program is compiled and every example
runs in its folder. The `liquid` commands of the CLI card run with the executable built
from the documented source. Each stdout (stderr for the failing command) must equal
`Examples/SiteGallery/Expected/` byte for byte, otherwise the lane fails with
"output drift". After changing an example:

```sh
python3 -B Scripts/documentation_gallery.py --write-expected   # review the diff of Expected/
python3 -B Scripts/documentation_gallery.py                    # check
```

`build-info.json` keeps the keys that admission checks (`documentationTracks`,
`sourceCommit`, `sourceInventorySHA256`, `runURL`, `sourceState`) and adds
`packageVersion`, `toolingCommit`, `toolingState` and the gallery's count and digest.
The landing page's `swift-liquid-docs:*` meta tags and every DocC header bar must
name the same version and commit; a main or local build carries a visible
"Development build" or "Local preview" banner and can never be labelled a release.

### Documenting the stable release

`Scripts/build_release_documentation.py` builds the site of the newest stable
release tag (`MAJOR.MINOR.PATCH`; prereleases and older tags are refused): the
DocC catalog, symbol graph, version, CLI and the engine that runs the gallery come
from a worktree of the tag's commit, while the templates, gallery examples and
scripts come from this checkout, whose commit is recorded as `toolingCommit`. The
tooling must be clean, the tag must name the documented commit and the source's
release identity must equal the tag. Without the preview banner, `build-info.json`
says `"documentationTracks": "release"` and records both revisions: the release
(`releaseTag`, `sourceCommit`, `sourceTree`) and the tooling (`toolingCommit`,
`toolingTree`, `toolingInventorySHA256`, `runURL`).

```sh
python3 -B Scripts/ci.py --lane release-docs        # newest stable tag, fetched from origin
python3 -B Scripts/build_release_documentation.py --tag 4.0.2 --out /tmp/release-docs --site /tmp/release-site
```

The `Swift 6.4 / Linux release-docs` job runs this lane for every pull request and
push and retains `site.tar.gz`, `site-transport.json`, `site.json` and
`gallery.json` as the artifact `liquid-linux-release-docs`: a downloadable preview
built without any deployment permission. To view it, unpack the tarball into a
folder and serve it as described under "Build and preview".

**Corrections to a tagged catalog.** A tag cannot change, but its articles can be
wrong about things that came later. The 4.0.2 Getting Started article selects
3.0.0 in "Add the package" and says the site tracks `main`. Such corrections are
listed in `Documentation/Site/corrections.json`. Each entry names the exact releases,
the catalog article, the digest of the tagged original, exact replacements that must
each match once and the digest of the result. The builder applies them to a copy of
the catalog (the tagged checkout stays clean), records them as
`documentationCorrections` in `build-info.json`, and checks the built quick start:
it must select the documented release (or the latest release) and must not claim to
track `main`. Historical statements, the API, examples and the release's own assets
stay as tagged. A new release with a correct article needs no entry; an entry for a
release whose article differs from the reviewed original fails the build.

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

GitHub Pages receives only the admitted site: the documentation of the latest
published stable release, from the `liquid-linux-release-docs` artifact of a
successful push-to-main correctness run. The development site `liquid-docs`
remains the main preview and the input of the archive lane; it is never deployed.
Compiler graphs, command logs and maintainer records are not website content.
Deployment requires a separate explicit main-only dispatch and a successful
exact-main correctness run: every matrix lane of `ci.yml`, strict archive and the
fail-closed summary. Pages/OIDC permissions remain confined to the deployment job,
which executes no checked-out source. PRs compile and verify documentation without
deploying it. Actions are pinned by commit; release qualification remains a
separate nine-lane obligation.

`documentation_admission.py` verifies the two revisions independently:

- **Tooling (main).** The dispatch names the run, its attempt and the main commit.
  The run is the exact push-to-main `ci.yml` run of that commit and attempt, every
  required job succeeded, main has not moved, and exactly one unexpired
  `liquid-linux-release-docs` artifact was created inside the successful
  `Swift 6.4 / Linux release-docs` job. Its receipt is the `release-docs` lane on
  the clean main commit and tree; `build-info.json` names that commit, tree, source
  inventory and run as `toolingCommit`, `toolingTree`, `toolingInventorySHA256` and
  `runURL`.
- **Release.** The dispatch names the tag. It must be GitHub's latest release, not
  a draft or prerelease, and no newer stable release may exist. The tag reference
  (annotated or lightweight) is resolved to its commit and that commit's tree;
  `releaseTag`, `packageVersion`, `sourceCommit`, `sourceTree` and `sourceState:
  clean` must match them. A version string alone is never enough.
- **Site.** The ZIP digest and size, the transport envelope, every file body and
  mode, the embedded `build-info.json`, the landing page's version/commit/tracks
  labels (no preview banner), the reviewed `documentationCorrections` for this tag
  and the built Getting Started page are checked before anything is written.

The run, main and the release are read again at the end of admission; any change
fails it. The deploy job then rechecks main and the release tag's commit with
read-only API calls (`PAGES_RECHECK` in `workflow_policy.py`), immediately before
`deploy-pages`, so an approval that waited while main or the tag moved publishes
nothing. If admission or the recheck fails, Pages keeps the last good website.

## Deploying the documentation

Only the maintainer approves a deployment. The operator, with that approval:

1. Waits for a **fresh** successful `Swift-Liquid CI` push run on the current main
   commit (after the change being published was merged). Never use a run of an
   older main commit, a pull request run or a run whose attempt was retried after
   the approval.
2. Collects the inputs:

   ```sh
   gh api repos/ThorFuchs/Swift-Liquid/branches/main --jq .commit.sha                         # main_commit
   gh api "repos/ThorFuchs/Swift-Liquid/actions/workflows/ci.yml/runs?branch=main&event=push&per_page=1" \
     --jq '.workflow_runs[0] | [.id, .run_attempt, .head_sha, .conclusion] | @tsv'            # run, attempt
   gh api repos/ThorFuchs/Swift-Liquid/releases/latest --jq .tag_name                          # release_tag
   ```

   The run's `head_sha` must equal `main_commit` and its conclusion must be `success`.
3. Optionally inspects the run's `liquid-linux-release-docs` artifact locally
   (unpack `site.tar.gz`, serve it under `/Swift-Liquid/`, see "Build and preview").
4. Dispatches `Deploy admitted release documentation` (`documentation.yml`) on
   `main`:

   ```sh
   gh workflow run documentation.yml --ref main \
     -f correctness_run_id=<run> -f correctness_run_attempt=<attempt> \
     -f main_commit=<main_commit> -f release_tag=<tag> \
     -f approval_record='<who approved, when and where>'
   ```

5. Approves the `github-pages` environment if it asks for a reviewer.
6. Verifies the live site against the admission record (`liquid-documentation-admission`):

   ```sh
   curl -fsS https://thorfuchs.github.io/Swift-Liquid/build-info.json   # releaseTag, sourceCommit, toolingCommit
   curl -fsS https://thorfuchs.github.io/Swift-Liquid/ | grep 'swift-liquid-docs:'
   curl -fsS https://thorfuchs.github.io/Swift-Liquid/data/documentation/documentation/gettingstarted.json | grep -o 'releases/tag/[0-9.]*'
   curl -fsSo /dev/null -w '%{http_code}\n' https://thorfuchs.github.io/Swift-Liquid/documentation/liquid/
   ```

**Recovery.** A failed admission or recheck deploys nothing and leaves the last
good website online; read `admission.json` in the `liquid-documentation-admission`
artifact, fix the cause, and dispatch again with a fresh run. If main moved, start
over at step 1. If a deployed site is wrong, fix it on `main` and deploy from the
next fresh run; there is no deployment from a pull request, a tag, an older run or
a local build. A new stable release needs no change
here: after it is published, the next main run's `release-docs` job documents it.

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
modified source. The deployed website documents the latest stable release and
names it in its header; development builds of `main` carry a banner and stay
previews. A release's compiled DocC archive remains associated with that version's
source and qualification evidence. Admission requires exactly the jobs of `ci.yml`
(`CHECKS` in `documentation_admission.py`, kept equal to `workflow_policy.py` by a
regression test).
