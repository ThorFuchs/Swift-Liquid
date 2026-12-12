# Exact registry rendering consumer

Use this standalone SwiftPM executable to exercise rendering and inspection
through the public byte-exact registry interfaces.

From the Swift-Liquid repository root, with Swift 6.4 or later:

```sh
swift run --package-path Examples/ExactRegistryConsumer LiquidExactRegistryConsumer
```

The example covers source and parsed roots across ordinary, diagnostic and
measured rendering APIs; distinct Unicode spellings, partial selection,
nested rendering, dependency graphs, metrics, and bounded admission. Output
contains tab-separated observations and the success markers
`U3_TWO_PUBLIC_GRAPH_APIS<TAB>PASS` and `U2_EIGHT_PUBLIC_APIS<TAB>PASS`.
The historical marker names identify the original qualification slices.

The manifest uses a local path to the checkout, not a separately resolved
public release. For application installation see the
[main README](../../README.md#installation).
Read the [registry rendering guide](../../Documentation/ExactRegistryRendering.md)
and [dependency inspection guide](../../Documentation/ExactRegistryDependencies.md)
for the exact-name policies and limitations. The
[registry identity consumer](../RegistryConsumer/README.md) demonstrates
name resolution alone.
