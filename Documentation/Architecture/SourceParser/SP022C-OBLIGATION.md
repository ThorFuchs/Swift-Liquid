# SP02.2c integer-text overflow obligation

The inherited range conversion accepts a signed decimal prefix after ASCII
whitespace. The SP02.2a correction preserves representable prefixes
exactly. Prefix conversion currently returns the same nil result for an
out-of-domain integer and an unrecognized prefix. The existing numeric
fallback then applies its historical conversion behavior.

For the context string value "-9223372036854775809", the source
`{{ (1..value) }}` renders `1..-9223372036854775808` on the frozen and
SP02.2b Swift sources. Pinned Liquid 5.14.0 renders
`1..-9223372036854775809`. For the positive value
"9223372036854775808", Swift reports a range-bound error and Ruby retains
the exact value. Both values lie outside the Swift Int domain. The
reference and all three-mode Swift observations are retained in the
SP02.2a/b domain-boundary evidence.

A future range-specific implementation can distinguish an exactly
representable integer prefix, a syntactically recognized but overflowing
integer prefix, and other input spellings. Preserve the established
finite-decimal path, signed prefix rules, whitespace handling and
evaluation-error precedence. A change to overflow handling changes
previously admitted behavior and requires separate RED/GREEN, corpus,
consumer, resource and performance qualification before SP05 release
qualification. This obligation does not alter the SP02.3 condition
grammar or the global numeric coercion path.
