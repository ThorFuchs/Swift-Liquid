# Primitive numeric sort precision

A separately observed adjacent precision defect affected primitive-array
`sort`: its scalar comparator converted native integers through `Double`.
The comparator now compares native integers directly and uses the existing
exact mixed Int/finite-Double helper for native mixed pairs. All other value
admission, nonfinite behavior and fallback comparisons retain their existing
paths. This is separate from the property-sort correction.

The pinned Ruby and frozen Swift outputs, committed RED controls and exact
source qualification are retained. The change can alter already authorized
sort output near binary64 precision boundaries; it does not introduce
arbitrary-precision values or a general numeric coercion redesign.
