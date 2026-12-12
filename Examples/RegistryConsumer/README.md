# Registry identity consumer

Use this standalone SwiftPM executable to see the public byte-exact template
registry and name-resolution contract without rendering the registered content.

From the Swift-Liquid repository root, with Swift 6.4 or later:

```sh
swift run --package-path Examples/RegistryConsumer LiquidRegistryConsumer
```

The example checks scalar-distinct names, the optional `.liquid` fallback,
missing names, bounded lookup and concurrent reuse. Successful execution
includes `U1_REGISTRY_ONLY<TAB>PASS` in its tab-separated output.
A raw registry entry is stored without parsing; this example deliberately
does not qualify its content for rendering.

The manifest uses a local path to the checkout so it exercises that source,
not an independently resolved version. For application installation see
the [main README](../../README.md#installation) and
[package discovery](../../Documentation/PackageDiscovery.md).
For the registry contract see [exact template names](../../Documentation/ExactTemplateRegistry.md);
for rendering and dependency inspection see the
[exact registry consumer](../ExactRegistryConsumer/README.md).
