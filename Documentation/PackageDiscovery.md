# Package discovery and installation

The canonical package URL is
`https://github.com/ThorFuchs/Swift-Liquid.git`. Public releases use immutable
semantic-version tags; select an available version from the
[published releases](https://github.com/ThorFuchs/Swift-Liquid/releases). The README
links to release notes, qualification archives, Apache-2.0 terms and the hosted
[documentation](https://thorfuchs.github.io/Swift-Liquid/). `.spi.yml` directs the
package index to that same documentation site.

## Verify a public installation

Use Swift tools/compiler 6.4 or later, in Swift language mode 6. To build the
published 4.2.1 CLI from a clean directory:

```sh
git clone --branch 4.2.1 --depth 1 https://github.com/ThorFuchs/Swift-Liquid.git
cd Swift-Liquid
swift build -c release --product liquid
swift run -c release liquid --version
```

Expected version output: `Swift-Liquid 4.2.1`.

Select the supported Xcode using `DEVELOPER_DIR` if your default compiler is older.
For a library target, use the repository URL and `Liquid` product shown in the
[README](../README.md#installation). From 4.0 the root package depends only on
[Swift-JSON](https://github.com/ThorFuchs/Swift-JSON)'s `JSON` product, from 4.2 also its `JSONSchema` product (2.0.0 up to but excluding 3.0.0 since 5.0; 1.14.0..<3.0.0 in 4.0.2–4.x);
through 3.0.x it had no package dependencies. Foundation and Swift Testing are supplied by the SDK/toolchain.

```sh
python3 -B Scripts/ci.py --lane installation
```

This additional qualification lane checks the immutable 1.3.0 compatibility anchor,
not a moving branch or an unpublished candidate version. It clones the tag through
the public URL, verifies its peeled commit, dumps the root package graph, builds
the release CLI and checks version/render/validation behavior. A separate fresh
consumer resolves the public package URL at exact version 1.3.0 and executes the
public examples. Source, build scratch, dependency stores, configuration and module
caches are temporary and fresh; global Git credentials/configuration are disabled.
The receipt retains commands, resolved revision, manifest, lockfile and output hash.
No build output, reference clone or credentials enter Git.

The native and clean-archive lanes separately qualify public consumers.
The installation lane complements those checks by testing the historical
published URL anchor. It is part of routine CI and release-evidence admission.

### Published 3.0.0 verification

On 12 December 2026 the maintainer verified a fresh public clone and an
independent SwiftPM consumer at exact version 3.0.0. Both resolved
`8a5d7ebb3847db905a3e2303be7c170666035877`; CLI build, version, rendering and
validation passed with Apple Swift 6.4.2 on ARM64 macOS. The consumer executed
its public examples, reported both package products and resolved zero
transitive packages. All four public release asset digests matched.
This post-publication verification is distinct from the 1.3.0 CI anchor.
See the [published release](https://github.com/ThorFuchs/Swift-Liquid/releases/tag/3.0.0) and [G7 closure](https://github.com/ThorFuchs/Swift-Liquid/pull/46).

## Package-index status

The one-URL [registration PR #15709](https://github.com/SwiftPackageIndex/PackageList/pull/15709)
was merged into the official package list on 2026-10-15 at commit
`7673fcc82964a8619d1b3b6b523f241661ef4832`. The registered URL is
`https://github.com/ThorFuchs/Swift-Liquid.git`. Before submission, the list was
refreshed and checked for equivalent URLs and pending registrations; the patch
preserved its case-insensitive ordering and `.git` suffix.

Registration acceptance and live ingestion are separate. A live package page and
its compiler/platform matrix have not been qualified here, so no index badge or
index build claim is added. The index's
[inclusion requirements](https://github.com/SwiftPackageIndex/PackageList#the-swift-package-index)
include a public valid package, a semantic-version release, successful compilation
and valid `swift package dump-package` output. Our installation receipt checks
those package properties with Swift 6.4; it does not imply that the index offers
every required compiler. Recheck the live page before adding its badges.

## Platform claims

The 4.0.0 release source passed every required CI job and the nine release lanes with
Swift 6.4.2; the release's qualification archive retains the receipts and runner
identities. The published 3.0.0 source
was qualified on macOS ARM64 and Ubuntu 24.04.5 LTS on x86_64 and ARM64 (see the
exact-source [G4 admission](https://github.com/ThorFuchs/Swift-Liquid/pull/46)). The four Apple simulator-SDK
gates establish compilation, not execution on devices or older OS versions.
4.0 declares deployment minimums of macOS 15, iOS 18, tvOS 18, watchOS 11 and
visionOS 2 (ADR 0001); 3.0.x declared macOS 14, iOS 17, tvOS 17, watchOS 10 and
visionOS 1. The required `Swift 6.4 / WASI` CI job builds for
`wasm32-unknown-wasip1` with the Swift 6.4.2 WASM SDK and runs the library tests and
the `liquid` CLI under wasmtime (`python3 -B Scripts/ci.py --lane wasi`). 3.0.x makes
no WASI claim, and browser execution is not qualified. Index badges, if added
later, report the index's own observed matrix and must not replace these distinctions.
