import Testing
import Foundation
import CryptoKit

/// Repo-level invariants that guard launch blockers. They read checked-in files
/// from the working tree (located from this file's path), so they are
/// deterministic: no network, no clock, no app launch.
struct RepoInvariantTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ rel: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(rel), encoding: .utf8)
    }

    @Test("REQ-009#0c71 no transcript content reaches /tmp or an unredacted log")
    func logHygieneScriptPasses() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.root.appendingPathComponent("tools/check-log-hygiene.sh").path]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        p.waitUntilExit()
        let log = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(p.terminationStatus == 0, "\(log)")
        #expect(log.contains("log hygiene: PASS"))
    }

    @Test("REQ-010#973e notarization is gated on the exact hardened-runtime flag and no library-validation bypass")
    func notarizeScriptGatesOnRuntimeFlag() throws {
        let script = try text("notarize-dmg.sh")
        let gate = try #require(script.range(of: "flags=0x10000(runtime)"))
        let submit = try #require(script.range(of: "notarytool submit"))
        #expect(gate.lowerBound < submit.lowerBound, "flag check must run before notarization")
        #expect(script.contains("--options runtime"))
        #expect(script.contains("disable-library-validation"))
        #expect(!(try text("SimpleDictation-dist.entitlements")).contains("com.apple.security.cs.disable-library-validation"))
    }

    @Test("REQ-013#a049 the app keeps a macOS 14.0 deployment target")
    func deploymentTargetIsMacOS14() throws {
        let yml = try text("project.yml")
        #expect(yml.contains("macOS: \"14.0\""))
        #expect(yml.contains("MACOSX_DEPLOYMENT_TARGET: \"14.0\""))
        #expect(!yml.contains("MACOSX_DEPLOYMENT_TARGET: \"26"))
    }

    @Test("REQ-014#0c67 NOTICE records the sha256 of the vendored libneedle.a")
    func noticeMatchesVendoredLibrary() throws {
        let lib = try Data(contentsOf: Self.root.appendingPathComponent("Vendor/Needle/libneedle.a"))
        #expect(!lib.starts(with: Data("version https://git-lfs".utf8)),
                "libneedle.a is a Git LFS pointer; run git lfs pull")
        let digest = SHA256.hash(data: lib).map { String(format: "%02x", $0) }.joined()
        let notice = try text("Vendor/Needle/NOTICE")
        #expect(notice.contains(digest), "NOTICE sha256 is stale; library is \(digest)")
        #expect(notice.contains("minos"))
    }
}
