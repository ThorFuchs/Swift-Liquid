# Public surface implementation roadmap — proposed

1. Ratify API-01 value, render, profile, diagnostic, source-coordinate, cancellation and limit decisions; complete its per-symbol semantic review.
2. Close independent Q1 parser and sanitizer qualification under its own authority; do not make CLI design a qualification substitute.
3. Ratify CLI command aliases, exact migration, filesystem and stdin ownership, diagnostics and exit taxonomy.
4. Implement typed CLI command model and compatibility forwards in isolation; retain schema-1 fixtures, collision/alias/atomicity tests, Swift consumer and executable qualification.
5. Add only separately approved engine capability combinations; use the existing evaluator and admission, with no secondary engine.
6. Qualify help, completion, version injection and installation on explicitly supported platforms; obtain release authorization independently.
