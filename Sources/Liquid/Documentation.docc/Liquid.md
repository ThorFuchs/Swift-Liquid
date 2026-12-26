# ``Liquid``

Shopify Liquid templates for Swift 6.4, with Sendable values and reusable templates.

## Overview

Swift-Liquid exposes a focused engine for Shopify's open-source Liquid core.
Create a ``LiquidEngine``, supply an ordered ``LiquidObject`` context, and render
source directly or keep a parsed ``LiquidTemplate`` for repeated use.
Each invocation owns its variables, scopes, counters, output, and execution budget.

```swift
let output = try await LiquidEngine().render(
    template: "Hello, {{ name | upcase }}!",
    context: ["name": "Swift"]
)
```

The library performs no implicit filesystem or network access. Supply partial
templates explicitly, or through a ``LiquidTemplateCache``; its opt-in
``LiquidDirectorySource`` is the only code that reads files, and only when a host
creates it. Output follows Liquid's escaping behavior: use `escape`
or `escape_once` when inserting text into HTML.

## Topics

### Start here

- <doc:GettingStarted>
- <doc:CommandLine>
- <doc:TestingAndConformance>

### Rendering

- ``LiquidEngine``
- ``LiquidTemplate``
- <doc:RenderingAndPartials>
- <doc:Dates>
- <doc:ErrorRecovery>
- ``LiquidRenderResult``
- ``LiquidDiagnostic``

### Typed reports and diagnostics

- <doc:ReportRendering>
- ``LiquidRenderReport``
- ``LiquidReportOptions``
- ``LiquidComposition``
- ``LiquidExecutionPolicy``
- ``LiquidOperationFailure``
- ``LiquidIssue``
- ``LiquidDiagnosticCode``
- ``LiquidOperationPhase``
- ``LiquidSourceID``
- ``LiquidSourceLocation``
- ``LiquidSourceExtent``
- ``LiquidResource``

### Explicit host capabilities

- <doc:HostCapabilities>
- ``LiquidHostObject``
- ``LiquidHostProperty``
- ``LiquidHostDynamicProperty``
- ``LiquidHostIndexer``
- ``LiquidHostIndexKey``
- ``LiquidHostFailure``
- ``LiquidHostNode``
- ``LiquidHostNodeProperty``
- ``LiquidHostNodeResult``
- ``LiquidHostArrayElement``

### Application filters

- <doc:CustomFilters>
- ``LiquidFilter``
- ``LiquidFilterFailure``

### Template inspection

- <doc:TemplateInspection>
- ``LiquidTemplateInspection``

### Typed templates

- <doc:TypedTemplates>
- ``LiquidTemplateContract``
- ``LiquidContractType``
- ``LiquidContractEnvironment``
- ``LiquidContractFinding``

### Exact-name registry

- <doc:ExactTemplateRegistry>
- <doc:ExactRegistryRendering>
- <doc:ExactRegistryDependencies>
- ``LiquidTemplateRegistry``
- ``LiquidTemplateSource``
- ``LiquidMemoryTemplateSource``
- ``LiquidDirectorySource``
- ``LiquidTemplateCache``
- ``LiquidTemplateCacheError``
- ``LiquidTemplateSourceError``

### Partial dependencies

- <doc:PartialDependencies>
- ``LiquidDependencyInspection``
- ``LiquidDependencyNode``
- ``LiquidDependencyNodeID``
- ``LiquidDependencyEdge``
- ``LiquidDependencyLimits``

### Opt-in render metrics

- <doc:RenderMetrics>
- ``LiquidRenderMetrics``
- ``LiquidMeasuredRenderResult``

### Input values

- ``LiquidValue``
- ``LiquidObject``
- ``LiquidJSONError``
- ``LiquidJSONNumberPolicy``
- <doc:ValuesAndJSON>
- <doc:JSONContexts>

### Operation behavior

- ``LiquidSyntaxMode``
- ``LiquidLimits``
- ``LiquidError``
- <doc:LimitsAndConcurrency>
