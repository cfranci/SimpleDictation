import Testing
import Foundation
import CoreGraphics
import ImageIO
import CryptoKit

/// REQ-012: non-production builds carry a labeled DEV or TEST border frame on the
/// app icon; an unframed icon means production. Deterministic: reads checked-in
/// icons and runs the build-phase script against temp directories, so no Xcode
/// build or app launch is involved.
struct IconFrameTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static func url(_ rel: String) -> URL { root.appendingPathComponent(rel) }
    private static let prod = url("AppIcon.icns")
    private static let dev = url("design/env-icons/AppIcon-DEV.icns")
    private static let test = url("design/env-icons/AppIcon-TEST.icns")

    private func sha(_ u: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: u)).map { String(format: "%02x", $0) }.joined()
    }

    /// RGBA of the widest image in an .icns at a point given in 1024-canvas coordinates.
    private func pixel(_ icns: URL, x: Int, y: Int) throws -> (r: Int, g: Int, b: Int, a: Int) {
        let src = try #require(CGImageSourceCreateWithURL(icns as CFURL, nil))
        let images = (0..<CGImageSourceGetCount(src)).compactMap { CGImageSourceCreateImageAtIndex(src, $0, nil) }
        let img = try #require(images.max { $0.width < $1.width })
        #expect(img.width >= 512, "need a large rep to sample the border")
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try #require(CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = x * w / 1024, py = y * h / 1024      // buffer row 0 is the top
        let i = (py * w + px) * 4
        return (Int(buf[i]), Int(buf[i + 1]), Int(buf[i + 2]), Int(buf[i + 3]))
    }

    private func near(_ p: (r: Int, g: Int, b: Int, a: Int), _ r: Int, _ g: Int, _ b: Int, tol: Int = 10) -> Bool {
        abs(p.r - r) <= tol && abs(p.g - g) <= tol && abs(p.b - b) <= tol && p.a > 250
    }

    /// Runs tools/apply-env-icon.sh against a scratch bundle that starts with the production icon.
    private func runPhase(configuration: String, buildEnv: String? = nil, startingIcon: URL = prod) throws
        -> (status: Int32, icon: URL, output: String) {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sd-icon-\(UUID().uuidString)")
        let res = tmp.appendingPathComponent("SimpleDictation.app/Contents/Resources")
        try FileManager.default.createDirectory(at: res, withIntermediateDirectories: true)
        let icon = res.appendingPathComponent("AppIcon.icns")
        try FileManager.default.copyItem(at: startingIcon, to: icon)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.url("tools/apply-env-icon.sh").path]
        var env: [String: String] = ["PATH": "/usr/bin:/bin", "CONFIGURATION": configuration,
                                     "SRCROOT": Self.root.path, "TARGET_BUILD_DIR": tmp.path,
                                     "UNLOCALIZED_RESOURCES_FOLDER_PATH": "SimpleDictation.app/Contents/Resources"]
        if let buildEnv { env["SD_BUILD_ENV"] = buildEnv }
        p.environment = env
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        try p.run(); p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (p.terminationStatus, icon, out)
    }

    @Test("REQ-012#0370 the DEV and TEST icons are distinct from production and from each other")
    func framedIconsDifferFromProduction() throws {
        let hashes = [try sha(Self.prod), try sha(Self.dev), try sha(Self.test)]
        #expect(Set(hashes).count == 3, "production, DEV and TEST icons must all differ")
    }

    @Test("REQ-012#0370 the DEV icon has an orange border, the TEST icon a purple one, production neither")
    func borderPixelsAreVisible() throws {
        // Left edge of the squircle art, mid-height: the middle of the 44 px border stroke.
        let (x, y) = (122, 512)
        #expect(near(try pixel(Self.dev, x: x, y: y), 255, 149, 0), "DEV border should be orange")
        #expect(near(try pixel(Self.test, x: x, y: y), 175, 82, 222), "TEST border should be purple")
        let p = try pixel(Self.prod, x: x, y: y)
        #expect(!near(p, 255, 149, 0) && !near(p, 175, 82, 222), "production icon must be unframed")
        // Label pill at the bottom centre is also frame-coloured, so the label is not just a thin line.
        #expect(near(try pixel(Self.dev, x: 338, y: 843), 255, 149, 0))
    }

    @Test("REQ-012#0370 a Debug build gets the DEV frame and SD_BUILD_ENV=TEST gets the TEST frame")
    func nonReleaseBuildsAreFramed() throws {
        let debug = try runPhase(configuration: "Debug")
        #expect(debug.status == 0, "\(debug.output)")
        #expect(try sha(debug.icon) == sha(Self.dev))
        let testBuild = try runPhase(configuration: "Debug", buildEnv: "TEST")
        #expect(testBuild.status == 0, "\(testBuild.output)")
        #expect(try sha(testBuild.icon) == sha(Self.test))
    }

    @Test("REQ-012#0370 a Release build keeps the unframed production icon and refuses a framed one")
    func releaseStaysUnframed() throws {
        let release = try runPhase(configuration: "Release")
        #expect(release.status == 0, "\(release.output)")
        #expect(try sha(release.icon) == sha(Self.prod), "Release must not modify the icon")
        let sneaky = try runPhase(configuration: "Release", startingIcon: Self.dev)
        #expect(sneaky.status != 0, "a Release bundle carrying the DEV frame must fail the build")
    }

    @Test("REQ-012#0370 an unknown SD_BUILD_ENV is rejected instead of silently shipping an unlabeled icon")
    func rejectsUnknownEnvironmentName() throws {
        let bad = try runPhase(configuration: "Debug", buildEnv: "PROD")
        #expect(bad.status != 0)
        #expect(try sha(bad.icon) == sha(Self.prod))
    }

    @Test("REQ-012#0370 icon tools live in tools/icons and never write into another checkout")
    func iconToolsAreSelfContained() throws {
        let dir = Self.url("tools/icons")
        let names = try FileManager.default.subpathsOfDirectory(atPath: dir.path)
            .filter { $0.hasSuffix(".swift") || $0.hasSuffix(".py") || $0.hasSuffix(".sh") }
        #expect(names.count >= 7, "expected the icon generators under tools/icons, found \(names)")
        for n in names {
            let text = try String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8)
            #expect(!text.contains("/Users/"), "\(n) hardcodes a user path")
        }
        #expect(!FileManager.default.fileExists(atPath: Self.url("generate_icon.py").path), "stray root-level icon script")
        #expect(FileManager.default.fileExists(atPath: Self.url("tools/icons/README.md").path))
    }
}
