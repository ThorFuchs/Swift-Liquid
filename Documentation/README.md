# Swift-Liquid developer documentation

Start with the [README](../README.md#installation) or the
[Getting Started guide](../Sources/Liquid/Documentation.docc/GettingStarted.md).
The [documentation site](https://thorfuchs.github.io/Swift-Liquid/) contains the
compiled [API reference](https://thorfuchs.github.io/Swift-Liquid/documentation/liquid/)
and the guides. Use an available release's compiled DocC archive for version-bound
reference; the site tracks admitted development on `main`.

## Start building

| I want to… | Guide |
| --- | --- |
| Install the library or CLI | [Package discovery](PackageDiscovery.md) |
| Render and reuse templates | [Application reuse](Reuse.md) · [Rendering and partials](../Sources/Liquid/Documentation.docc/RenderingAndPartials.md) |
| Work with typed inputs | [Values and JSON](../Sources/Liquid/Documentation.docc/ValuesAndJSON.md) |
| Choose error handling, composition and metrics | [Report rendering](ReportRendering.md) · [Errors](Errors.md) · [Metrics](Metrics.md) |
| Expose application functionality | [Custom filters](CustomFilters.md) · [Host properties and capabilities](HostObjects.md) |
| Inspect a template or dependency graph | [Inspection](Inspection.md) · [Dependencies](Dependencies.md) |
| Preserve byte-exact partial names | [Registry](ExactTemplateRegistry.md) · [Rendering](ExactRegistryRendering.md) · [Dependency graphs](ExactRegistryDependencies.md) |
| Use the CLI or migrate scripts | [CLI](CLI.md) · [3.0 migration](CLI-Migration-3.0.md) |

## Language, safety and compatibility

- [Language contract](Language.md), [assignment targets](AssignmentTargets.md), [date behavior](Dates.md), and [closed system environment](SystemEnvironment.md).
- [Limits and concurrency](../Sources/Liquid/Documentation.docc/LimitsAndConcurrency.md), [security reporting](../SECURITY.md), and [support](../SUPPORT.md).
- [Peer API crosswalk](Comparisons/README.md) and [conformance evidence](Conformance.md).

## Upgrading and examples

Read the [3.0 upgrade notes](Releases/3.0.0.md) and [change register](Releases/3.0-Change-Register.md).
The eight independent public consumer packages cover
[rendering](../Examples/Consumer), [filters](../Examples/FiltersConsumer),
[inspection](../Examples/InspectionConsumer), [metrics](../Examples/MetricsConsumer),
[dependencies](../Examples/DependencyConsumer), [registries](../Examples/RegistryConsumer),
[exact registries](../Examples/ExactRegistryConsumer), and [reports](../Examples/ReportConsumer).
The [README consumer](../Examples/READMEConsumer) separately compiles the README examples.

Previous release notes: [2.0.0](Releases/2.0.0.md) · [1.3.1](Releases/1.3.1.md) ·
[1.3.0](Releases/1.3.0.md) · [1.2.0](Releases/1.2.0.md) · [1.1.0](Releases/1.1.0.md).
See the [changelog](../CHANGELOG.md) for release history.

## Contributing and engineering evidence

The following records are for contributors and maintainers. Historical observations,
proposals and checkpoints are not current API guidance.

- [Contributing](../CONTRIBUTING.md), [architecture](Architecture/README.md),
  [extraction provenance](Architecture/ExtractionManifest.json), [documentation tooling](DocumentationTooling.md),
  [contribution isolation](ContributionIsolation.md), [testing](Testing.md),
  [maintenance and CI](Maintenance.md), [quality sprints](QualityRoadmap.md) and [release plan](ReleasePlan.md).
- [Independent suite](LQ1/README.md), [local conformance console](ConformanceConsole.md),
  [historical unexecuted-case review](LQ1/UNEXECUTED-CASE-REVIEW.md), [LQ1-R2 triage](LQ1-R2/README.md),
  [LQ1-R3 review](LQ1-R3/README.md) and [U4-Q registry audit](U4-Q/README.md).
- [Performance methodology](Performance.md) and [measured maintenance](MeasuredMaintenance.md):
  historical reviews [1.3.1](PerformanceReview-1.3.1.md), [interpolation](PerformanceReview-Interpolation.md),
  [caller/date](PerformanceReview-CallerDate.md), [recurring date](PerformanceReview-RecurringDate.md),
  [CPU/executor tracing](PerformanceReview-DateTracing.md), [date recognition](PerformanceReview-DateRecognition.md),
  [parser operations](PerformanceReview-ParserOperations.md) and [date optimizations](PerformanceReview-DateOptimizations.md)
  ([data](PerformanceReview-DateOptimizations-Data.md)).
- Historical roadmaps: [1.1](Roadmap-1.1.md), [1.2](Roadmap-1.2.md), [1.3](Roadmap-1.3.md),
  [2.1](Roadmap-2.1.md) and [upstream feature review](Architecture/UpstreamFeatureReview.md).
