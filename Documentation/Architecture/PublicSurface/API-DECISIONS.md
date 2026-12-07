# API decisions — proposals pending Control Tower review

| ID | Recommendation | Source basis and alternatives | Cost / compatibility / open question |
|---|---|---|---|
| SL3-API-D01 | Retain engine + `LiquidTemplate`; defer compile convenience. | `LiquidEngine.swift`, `LiquidTemplate.swift`; alternative engine-bound compile. | Low; audit profile/capacity compatibility and source identity. |
| SL3-API-D02 | Explore typed request plus report; retain simple String return. | Render overloads in `LiquidEngine.swift`; alternative options bag. | Medium/high: existing combinations do not cover the Cartesian product; pre-effect rejection and error precedence need proof. |
| SL3-API-D03 | Adopt stable structured codes and honest optional original-source locations. | `LiquidError.swift`, `LiquidRenderResult.swift`, `Documentation/Errors.md`. | High public-contract cost; define error mapping, codes, source identity and CLI schema. |
| SL3-API-D04 | Preserve `LiquidValue`/ordered `LiquidObject`; defer Encodable bridge. | `LiquidValue.swift`; alternative implicit reflection rejected. | Low now; bridge needs explicit order, date, numbers, resource and cancellation policy. |
| SL3-API-D05 | Keep exact registry as advanced route and preserve dictionary/lazy routes. | `Documentation/ExactRegistryRendering.md`, `ExactTemplateRegistry.md`. | Medium; prepared-registry semantics and failure precedence require separate design. |
| SL3-API-D06 | Preserve engine filters and explicit registered host capabilities. | `LiquidFilter.swift`, `LiquidHostObject.swift`, `Documentation/HostObjects.md`. | Low for retention; typed filter invocation and unsupported capability combinations need probes. |
| SL3-API-D07 | Keep finite existing capacities, invocation budgets and cooperative cancellation. | `LiquidLimits.swift`, `Documentation/Errors.md`. | Review coupling of syntax and render depth, reference clock scope and validation precedence; no capacity increase. |
| SL3-API-D08 | Keep standard grammar, filters, host capabilities and versioned profiles distinct; custom tags remain deferred. | `LiquidExtensionProfile.swift`, `Documentation/LQ1/Decisions/E2-custom-tags.md`. | Future grammar design; no public parser internals or implicit host access. |
| SL3-API-D09 | Retain useful compatibility overloads; freeze only after declaration review and consumer evidence. | Both compiler symbol graphs and release notes. | Per-declaration source and semantic classification remains open; 2.0 graph identity intersection is insufficient. |

All recommendations remain unratified. Developer examples and current executable evidence are in `CONSUMER-JOURNEYS.md`; source references and full signatures are in `PUBLIC-API-INVENTORY.json`. Implementation cost is qualitative and needs engineering estimation.
