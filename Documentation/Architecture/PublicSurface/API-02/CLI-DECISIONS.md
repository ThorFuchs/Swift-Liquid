# CLI decision register — proposals, not ratified

| ID | Recommendation | API-01 dependency and remaining evidence |
|---|---|---|
| SL3-CLI-D01 | Add explicit `inspect template/dependencies`; forward `analyze` unchanged. | D01/D05/D09; alias and schema byte compatibility probes. |
| SL3-CLI-D02 | Use typed dependency-free CLI model initially. | D09; completion/help/man cost and comparable binary measurements remain open. |
| SL3-CLI-D03 | Retain flags; prefer explicit bounded JSON configuration. | D07; schema/version, duplicate keys and validation precedence undecided. |
| SL3-CLI-D04 | Reject double stdin and output/input aliases; unify partial admission deliberately. | D04/D05/D07; alias, races, source/name identity and migration. |
| SL3-CLI-D05 | One versioned JSON diagnostic document on stderr when selected. | D03 not ratified; stable codes, coordinates, redaction and early usage failures remain open. |
| SL3-CLI-D06 | Evaluate 0/2/3/4/5/6/7/8/70 taxonomy; preserve findings as success. | D03/D07; exact statuses, signal/cancellation and compatibility need approval. |
| SL3-CLI-D07 | Root syntax validation only by default; keep separate non-executing inspection. | D01/D05; bundle validation separately decided. |
| SL3-CLI-D08 | Preserve schema-1 metrics and independent write after output. | D02/D07; late write failure and any new result semantics require qualification. |
| SL3-CLI-D09 | Generate command help/completion/manual from one typed definition; release-generated version. | D09; no working generation or version source yet. |
| SL3-CLI-D10 | Keep SwiftPM source installs; defer Homebrew and binaries. | D09; platform qualification and provenance not implied. |
