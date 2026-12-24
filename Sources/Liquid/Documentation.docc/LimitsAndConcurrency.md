# Limits and concurrency

Use independent rendering state with finite operation capacities.

## Concurrent calls

``LiquidEngine``, ``LiquidTemplate``, ``LiquidObject``, and ``LiquidValue`` are
Sendable. A parsed template can be shared by concurrent tasks. Each invocation
creates separate variables, scopes, loop counters, temporary output, and budget
state. There is no implicit global cache or mutable template registry.

The render entry points are `@concurrent`: awaited from the main actor or any other
actor, a render and the application callbacks it starts run on the global concurrent
executor and leave the caller's actor free.

## Host performance

Most of the cost a host controls is outside the template language:

- **Parse once, render many times.** ``LiquidTemplate`` parses and validates in its
  initializer. Keep parsed templates and partial dictionaries for the lifetime of
  the process (a server) or the document (an editor) and share them between tasks;
  they are immutable and Sendable. Reparsing per request costs more than most renders.
- **Keep the engine.** A ``LiquidEngine`` holds only configuration. Create it once
  with its filters, limits and profile instead of once per render.
- **Keep parsing off the main actor.** Template initializers are synchronous, so
  parsing a large template on the main actor blocks the interface. Parse in a task
  and hand the template to the UI. Rendering is `async`; call it with `await` from a
  task, not from synchronous main-actor code.
- **Build the context once per render, and share the constant part.** Converting a
  model with `LiquidValue(encoding:)` or JSON with `LiquidValue(parsing:)` walks the
  whole value. Convert site-wide data once and combine it with the per-request part.
- **Pay only for the extension points you use.** A render that cannot reach an
  application filter, host object, replaced standard filter or custom tag runs on a
  generated synchronous path without per-call task frames. Filters that a template
  never calls do not slow it. Metrics, diagnostics and render origins are opt-in.
- **Check dependencies before serving.** ``LiquidEngine/inspectDependencies(_:templates:analysisLimits:)``
  finds missing partials and cycles without rendering; run it once at startup or
  when templates change, not per request.

The gallery's blog page and welcome e-mail examples on the
[documentation site](https://thorfuchs.github.io/Swift-Liquid/#gallery) follow
these rules.

## Finite limits

``LiquidLimits`` controls cumulative source bytes, output bytes, loop iterations,
syntax/render depth, evaluator steps, and admitted context values. The defaults
are finite. Invalid limits fail at operation entry. Nested partials share the
same invocation budget; the budget does not reset when entering a partial.
The standard profile keeps syntax and admitted-value depth at 64 and allows 384
active evaluator frames. Shopify scope depth is separately bounded at 100 and
produces a recoverable language error. An explicitly supplied `nestingDepth`, or
subsequent assignment to that property, also sets the rendering depth to the same
value. `renderingDepth` can subsequently be set independently, up to 384; its
exhaustion retains the `nestingDepth` operational error. Both profiles remain
finite and independent of input parsing and host-value admission.

```swift
let engine = LiquidEngine(limits: .init(loopIterations: 1_000))
```

These capacities describe logical owned operations. They are not wall-clock
deadlines, process-memory ceilings, or guarantees about Foundation/helper work.
Applications remain responsible for context retention and publication of output.

## Errors and cancellation

``LiquidError`` distinguishes syntax, rendering, quota, and value failures.
Cancellation is checked at operation entry and execution boundaries and remains
Swift's `CancellationError`. Treat a failed render as terminal; retrying with a
fresh full budget does not preserve a cumulative limit across separate operations.


Cancellation is cooperative. Application filters can suspend or perform work that
does not observe cancellation; the engine checks again when the callback returns
or throws. Logical capacities do not preempt host code. Deterministic tests cover
both callback exits and healthy engine reuse. Separate
[maintenance measurements](https://github.com/ThorFuchs/Swift-Liquid/blob/main/Documentation/MeasuredMaintenance.md)
retain observed response intervals, including scheduling, without a latency guarantee.

Output admission checks cancellation before its byte capacity, including final
delivery. This adds no evaluator-step charge and does not interrupt a synchronous
helper before it returns. A request can still race the last check and return.
