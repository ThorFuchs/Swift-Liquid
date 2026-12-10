// SPDX-License-Identifier: Apache-2.0
/// Release preparation replaces nil with the verified release metadata version.
/// Source builds therefore need no Git, network or runtime environment lookup.
enum CLIReleaseIdentity {
    static let releaseVersion: String? = "3.0.0"
    static let display = releaseVersion ?? "development"
}
