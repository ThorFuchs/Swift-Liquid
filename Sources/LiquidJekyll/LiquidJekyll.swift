// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Liquid

/// Jekyll's tags and filters as a Swift-Liquid extension profile (ADR-0002).
///
/// The profile follows Jekyll 4.4.1 over Swift-Liquid's Shopify Liquid core;
/// `markdownify` follows GitHub Pages' `CommonMarkGhPages`. Jekyll's site build is
/// not part of it: the host supplies `site` and `page` in the context, include sources
/// as templates named by their site path, and the page, post and file lists that
/// `link` and `post_url` search.
public enum LiquidJekyll {
    /// The profile's name, `jekyll`.
    public static let profileName = "jekyll"

    /// The standard filters that the profile replaces with Jekyll's versions.
    public static var replacedStandardFilters: Set<String> { JekyllFilters.replacedStandardFilters }

    /// Jekyll's filters.
    public static var filters: [LiquidFilter] { JekyllFilters.all }

    /// Jekyll's tags: `include` (replacing the standard tag), `include_relative`,
    /// `link`, `post_url` and `highlight`.
    public static var tags: [LiquidTagDefinition] { JekyllTags.all }

    /// The directory under which `include` looks up its file, as a template-name prefix.
    public static var includesDirectory: String { JekyllTags.includesDirectory }

    /// Makes the extension profile with Jekyll's tags and filters.
    public static func makeProfile() throws -> LiquidExtensionProfile {
        try LiquidExtensionProfile(name: profileName, filters: filters, replacingStandardFilters: replacedStandardFilters,
                                   tags: tags, replacingStandardTags: ["include"])
    }
}
#endif
