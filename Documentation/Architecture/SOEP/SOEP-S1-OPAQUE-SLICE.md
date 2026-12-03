# S1 native opaque-region slice

The experimental native scanner handles basic raw blocks and nested comment/raw islands within comments, including quoted shielding inside a pending apparent output, without delegating to the legacy framer. Protected records carry no executable payload. The focused controls compare output for nested comments, raw content and trim markers in each parser mode, and verify that a hidden host lookup in a comment stays inert while an independently framed lookup executes.

This is incomplete framing: unrelated inert tags inside comments, doc and inline comments, multiline Liquid, complete malformed-input diagnostics, full protected-child body classification and exhaustive existing fixture comparisons remain open. No full semantic, security, resource or conformance qualification is implied. The early tagged performance measurements refer to the earlier pre-opaque commit; this change requires its own measurements before any performance conclusion.

A subsequent focused increment adds standalone inline comments and inert tags inside comments, including quoted child protection. The original observation above is retained as historical evidence. Full comment-corpus, malformed-input and work-bound qualification remain open.

A further focused increment handles the admitted empty-header doc region and compares its protected output in all three modes. General malformed doc diagnostics and the complete doc/reference population remain unqualified.
