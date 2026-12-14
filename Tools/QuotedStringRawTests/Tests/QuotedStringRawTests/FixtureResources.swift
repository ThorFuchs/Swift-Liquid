// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Locates a JSON fixture in the test resource bundle.
///
/// Under WASI, Foundation's `Bundle.url(forResource:withExtension:subdirectory:)` returns a
/// path that drops the last character of the extension (`golden_liquid.jso`, Swift 6.4.2
/// WASM SDK). There the URL is composed from `bundleURL` and admitted only if the file
/// exists; every other platform uses the bundle lookup unchanged.
func fixtureURL(_ name: String, withExtension pathExtension: String = "json",
                subdirectory: String = "Fixtures") -> URL? {
    #if os(WASI)
    let url = Bundle.module.bundleURL.appendingPathComponent(subdirectory)
        .appendingPathComponent(name).appendingPathExtension(pathExtension)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
    #else
    return Bundle.module.url(forResource: name, withExtension: pathExtension, subdirectory: subdirectory)
    #endif
}
