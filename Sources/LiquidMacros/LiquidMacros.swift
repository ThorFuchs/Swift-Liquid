// SPDX-License-Identifier: Apache-2.0
//
// Extension macros (#112, ADR 0004). Everything they generate uses the public `Liquid`
// API, so each macro can be replaced by the code it writes. Without the `Macros` package
// trait this module is empty and swift-syntax is not part of the build.
#if Macros
import Liquid

/// Makes a function a Liquid filter: adds a computed `<function>Filter: LiquidFilter`.
///
/// The signature is the filter's definition:
/// - The first parameter, unlabeled, receives the filter input.
/// - Further unlabeled parameters are positional arguments, in order.
/// - Labeled parameters are named arguments; the label in snake_case is the name.
/// - A default value makes an argument optional, as does an optional type.
/// - A `LiquidFilterContext` parameter, with any label, receives the context.
///
/// Parameters and results are `LiquidValue`, `String`, `Int64`, `Double`, `Bool`,
/// `[LiquidValue]`, `LiquidObject` or optionals of these; a filter may also return
/// `LiquidFilterResult` to declare origins. Types are never coerced: a value of another
/// type, a missing required argument, an extra positional argument or an unknown named
/// argument throws `LiquidCallbackFailure`, which stays recoverable.
///
/// ```swift
/// @LiquidFilter
/// static func money(_ amount: Double, currency: String = "EUR") -> String { … }
/// // {{ price | money: currency: "USD" }}
/// ```
///
/// Inside a type the function must be `static`. The function may be `async` and `throws`;
/// an `async` function that takes a `LiquidFilterContext` or `LiquidTagCall` must be
/// `nonisolated(nonsending)` (or its module enables `NonisolatedNonsendingByDefault`).
/// - Parameters:
///   - name: The filter name; by default the function name in snake_case.
///   - origin: How results relate to the input and arguments when origins are recorded.
@attached(peer, names: suffixed(Filter))
public macro LiquidFilter(_ name: String? = nil, origin: LiquidFilterOriginBehavior = .unknown) =
    #externalMacro(module: "LiquidMacroPlugin", type: "LiquidFilterMacro")

/// Makes a function a custom Liquid tag: adds a computed `<function>Tag: LiquidTagDefinition`.
///
/// Parameters map to tag arguments as for ``LiquidFilter(_:origin:)``, without an input:
/// unlabeled parameters are positional, labeled ones named. A `LiquidTagCall` parameter
/// receives the call (`renderBody()`, `renderPartial(_:assigning:scope:)`, markup), and a
/// `LiquidFilterContext` parameter its context. The function returns the tag output.
///
/// ```swift
/// @LiquidTag(body: .liquid)
/// nonisolated(nonsending) static func box(_ style: String, call: LiquidTagCall) async throws -> String {
///     "<div class=\"\(style)\">" + (try await call.renderBody()) + "</div>"
/// }
/// // {% box "note" %}…{% endbox %}
/// ```
/// - Parameters:
///   - name: The tag name; by default the function name in snake_case.
///   - markup: How the markup is parsed; by default `.arguments` when the function takes
///     arguments, `.none` otherwise.
///   - body: Makes a block tag with this body; nil (the default) makes an inline tag.
@attached(peer, names: suffixed(Tag))
public macro LiquidTag(_ name: String? = nil, markup: LiquidTagMarkup? = nil, body: LiquidTagBody? = nil) =
    #externalMacro(module: "LiquidMacroPlugin", type: "LiquidTagMacro")

/// Collects a type's `@LiquidFilter` and `@LiquidTag` functions into an extension profile.
///
/// Adds `static var filters: [LiquidFilter]`, `static var tags: [LiquidTagDefinition]` and
/// `static var profile: LiquidExtensionProfile { get throws }`. Two members with the same
/// Liquid name are a compile-time error.
///
/// ```swift
/// @LiquidExtension("com.example.shop")
/// enum Shop {
///     @LiquidFilter static func money(_ amount: Double) -> String { … }
/// }
/// let template = try LiquidTemplate(source, extensionProfile: try Shop.profile)
/// ```
/// - Parameters:
///   - name: The profile component name: dot-separated lowercase identifiers.
///   - replacingStandardFilters: Standard filters that members of this type replace.
///   - replacingStandardTags: Standard tags that members replace; only `include`.
@attached(member, names: named(filters), named(tags), named(profile))
public macro LiquidExtension(_ name: String, replacingStandardFilters: Set<String> = [],
                             replacingStandardTags: Set<String> = []) =
    #externalMacro(module: "LiquidMacroPlugin", type: "LiquidExtensionMacro")
#endif
