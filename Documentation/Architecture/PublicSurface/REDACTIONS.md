# Local path redactions

Retained API review evidence originally captured absolute paths from the
maintainer's local worktrees. On 2026-12-13 those path prefixes were replaced
so that the public tree and source archives carry no personal home directories.
No other byte changed.

| Original prefix | Replacement |
| --- | --- |
| `/Users/<account>/.codex/worktrees/<worktree>/Swift-Liquid` | `$CHECKOUT` |
| `/Users/<account>` (remaining home directories) | `$HOME` |

The `EVIDENCE-MANIFEST.sha256` files, their `.sha256.sha256` seals and the
review records that cite them are intentionally unchanged: they describe the
evidence as it was reviewed. The original bytes remain available at commit
[`5cb4d51ed82b`](https://github.com/ThorFuchs/Swift-Liquid/tree/5cb4d51ed82b72dba7240fab3576096fdb726e85).
Use the original SHA-256 below to verify a file against its manifest entry and
the redacted SHA-256 to verify the current file.

| File | Original SHA-256 | Redacted SHA-256 | Paths |
| --- | --- | --- | ---: |
| `API-01-CONTINUATION/evidence/compile-matrix/parsed__closed_system__hosts__located.stderr` | `2948104057f200666652d1df9c38ea6dfa9482b6cb0ffcfccb6a8c0a4bf72692` | `027c45524ff54933a1943f118ea26d2b43fd96dd3bb23aa3fb62949943822514` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/parsed__closed_system__hosts__metrics.stderr` | `d0c71e3f8d8fee0ce40688ca2c342abb3d41a42d46432bb42e50f92b2f30390b` | `8a28d2b31330986564dc437fb31bd37d9bb2d92f8c5d3bdf217d4515323566df` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/parsed__closed_system__hosts__recovering.stderr` | `ee968cde52abad7210b73edd79762b63735aa8b0204a7d0336e072ab4b2c9c1f` | `18a4cfd54d7ff5046e0c0c866b0971505288b4e48e696eeb1685bdfa39ed2737` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/parsed__closed_system__hosts__recovering_metrics.stderr` | `4d7885ab7812c5964be64adc0aa8f1e52c84bb14feff0f4beae976419ba83b12` | `321de085636bd8f87ec8a672108482034526e891d7ca1334931b445fbfb625fc` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/parsed__closed_system__values__located.stderr` | `ca7cfba66983c49d550b0334a938c126b87dbcff5f8b81a2c88707d28ac83ef7` | `e10e2f9ee5880bf0597149e601c796351d3203d738b037b36205f3e271c1a8bb` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/parsed__lazy_resolver__hosts__metrics.stderr` | `ecd4c1095e010095333d07c400683bbbacd3191f815db15bb574ba3e6395278b` | `f0ff1a3ef258c69e5863c6e4136fdfacbeb436ca5d7e7b19ae519996d76d8bf3` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/parsed__lazy_resolver__hosts__recovering_metrics.stderr` | `96c936d87e9c93bd5c0a4db06500cba010c2df132fb3b9b7bce7704991879813` | `b4b67c76b073939b87bb7d17c2924b3faed688cd4dba987430d01962930bec94` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/raw__closed_system__hosts__located.stderr` | `fbe7a01a121388d2f81ed7beb8066c1d63177de1f1fc78cd774745fd04622edf` | `e099fe9090c14c5c8b3801a8a0a182eb7654b6e70c36fb1667fd399c0c980ddd` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/raw__closed_system__hosts__metrics.stderr` | `3e928ef2f45ed1661794eff73c7db7e96535ca0ef46d56f0ff7ae2dacc37d88f` | `d6132bd8c82d0b24937337519d47bb1574a0dcb57851edb3a6c31f925a62acba` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/raw__closed_system__hosts__recovering.stderr` | `72ba7e4ba30372213104a43296c9d9749f8cb917b9c4244d005d968b3fae9339` | `00ecc6467c46ea501deea47f695e2356f04fe655b34634e904502a84f8665bc7` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/raw__closed_system__hosts__recovering_metrics.stderr` | `9cbbab60a9b7bb617ce321b8bdd33f039e2dce9b943eefabfcf1cd628624adb0` | `069ed112e55e2e8d8e6c344f183b420f7bdbc510ac13b9f404db7ecde20b75f9` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/raw__exact_registry__values__located.stderr` | `a1529b7ff54c2a89477cc83ae11473950645dbef6138e7149a0cf8fc280e7978` | `286f330895a2f9ffaa5ccd4729e551c86659d9d3400503274ae604d2b5a07499` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/raw__lazy_resolver__hosts__metrics.stderr` | `e561232b89f099baab60d4142f15cf6dd6408135d14c2c35844ca3234e7e9e62` | `e4b22474b9e91916bd36ad9ed552b41877e1026f5d0385c81fe38ec7342e6eb9` | 1 |
| `API-01-CONTINUATION/evidence/compile-matrix/raw__lazy_resolver__hosts__recovering_metrics.stderr` | `2f1fbb82f395c17d1aff600d191f11ddc6133e7555b2bf2c0352a3ba0390c4c8` | `44814b1553744cc94088d0d0fa5d115ff039715109674d56bf4fc128e0d23642` | 1 |
| `API-01-CONTINUATION/evidence/runtime-package-attempt1.swift` | `7613d74f2c5ac1063e02374b62d7fb19c403db1f04e6cbe1c2b7d613de74afb2` | `ee91f0d986d1c58fe96c643673c3a9e94534eff043115393a5b094549e1c0a9d` | 1 |
| `API-01-CONTINUATION/probes/CandidatePackage.swift` | `494569339008115cee1fd54fc79cc37f08d33c50be5d7625838f90059ac24e0c` | `8f80de479ab8f3f380004133102936020f30e5730b4b5f690bbd87d9034892f9` | 1 |
| `API-01-CONTINUATION/probes/RuntimePackage.swift` | `d5027b939acd75432952cf2369800d414dec96f6bc640177606619c29ee78f17` | `fb385f02cf6a685fcfb26b62e8bbf4362ef4c5b4dc51e655f6773880953bcf9b` | 1 |
| `API-01-CONTINUATION/probes/generate-review.py` | `616fda1e243206b991438f98e91c2bdb92c824fb50dd1036b40128ecddf32202` | `aee1008913038b92852c9321d0ad3bf727e065cb6772a17b3aafd7f4672a773d` | 1 |
| `API-02/evidence/prior-ci-native-receipt.json` | `022d28651d81aa35653b5dbbd812441eb8f233b076319d81b2d89c82e50e06c0` | `cd9aeddc2e8488e9519529d17852314eab0521744acc0409de1f1685c6cb4711` | 17 |
| `evidence/current-Liquid.symbols.json` | `d3c3c25508ffbb6b78925458cdcfd2ca91fedd8406f1d23326bed8aba6d22b67` | `13a806e87ea847036527b572d623b9d56f50cd6b550b877d064ce9811b7907a2` | 662 |
| `evidence/current-symbols-attempt1.log` | `36bf7e151f1d7e917dc348a0f9f2b3d100434d741d0fdd359d1e0dd850298b8d` | `c23d834fa56a5781b45c1e5f3ac44d168fac5da51d25aebf27bd145e0909ca93` | 6 |
| `evidence/current-symbols-attempt2.log` | `c4897902765fe0271f84240e765c3c428e72ce77d57bc4a009ef14751eb1d106` | `e81ae3937bb06fa34e0219689b99dcc849684b04abc9bf7bcfb7fa06dbc2413f` | 4 |
| `prototypes/CURRENT-Package.swift` | `86b33b719c76eac2939a2592ee370b5bcdb88ca463100abec0afdd13f5d837e1` | `23f026d6a2a4c7d4cfbc73bbf4c69557abee89354c6fd29ea83cdc5c1ff9ffc7` | 1 |
