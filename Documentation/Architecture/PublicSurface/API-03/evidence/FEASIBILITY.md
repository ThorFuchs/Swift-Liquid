# API-03 targeted feasibility

- Compiler: Apple Swift 6.4.2 (swiftlang-6.4.2.1.9), Swift language mode 6, macOS ARM64.
- Module: candidate `f649c43f9897a360fa484a7bbc3fc1c979f21649`, tree `889f3cb6a6611d3821038dbbc94f6f66c01f7775`, built during the retained API-01 extraction.
- Command: `xcrun swiftc -swift-version 6 -typecheck -I /private/tmp/api01-current-build/out/Products/Debug prototypes/Signatures.swift prototypes/Consumer.swift`.
- Result: exit 0 (`typecheck.exit`, `typecheck.log`). The prototype declarations use `fatalError` stubs and were never executed; this establishes type-checking only. It does not establish evaluator support, error mapping, cancellation, source provenance or runtime compatibility.
- Preserved predecessor evidence: API-01's existing dual-version consumer type-check and six matching runtime observations; 80 call shapes (26 accepted, 54 rejected); runtime callback witness limited to macOS 15 by its synchronization helper. API-02's 60 CLI checks and 26 behavior observations are separate historical receipts.
- Proposed CLI fixtures are expectations only, not results from an implemented command. Historical dual-stdin and alias observations remain unchanged in API-02 evidence.
