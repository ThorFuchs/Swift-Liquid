// SPDX-License-Identifier: Apache-2.0
// Standalone experimental RED: this deliberately records an unresolved resource-policy difference.
import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif
@main struct S1RAccountingWitness {
    static func main() throws {
        let source = "A{{ 'x' }}B"
        func oldSucceeds(_ ceiling: Int) -> Bool {
            do { var p = try SPParser(source, mode: .strict2, workCeiling: ceiling); _ = try p.parse(); return true }
            catch { return false }
        }
        func nativeSucceeds(_ ceiling: Int) -> Bool {
            do { let p = try SONativeInvocation(text: source, name: "root", limits: .default, workCeiling: ceiling); _ = try p.finish(mode: .strict2); return true }
            catch { return false }
        }
        let old = (1...128).first(where: oldSucceeds)!
        let native = (1...128).first(where: nativeSucceeds)!
        print("old=\(old) native=\(native)")
        if old != native { fputs("RED: work-ceiling outcomes differ\n", stderr); exit(1) }
    }
}
