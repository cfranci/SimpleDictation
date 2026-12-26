import Testing
import Foundation

struct TriggerFilePermissionsTests {
    private func mode(_ path: String) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        return ((attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1) & 0o777
    }

    private func scratch() throws -> String {
        let dir = NSTemporaryDirectory() + "sd-trigger-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("REQ-007#505a a newly created trigger file is 0600 in a 0700 directory")
    func createsOwnerOnly() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let dir = root + "/SimpleDictation"
        let file = dir + "/trigger"

        let watcher = TriggerWatcher(path: file) { _ in }
        withExtendedLifetime(watcher) {}

        #expect(try mode(dir) == 0o700)
        #expect(try mode(file) == 0o600)
    }

    @Test("REQ-007#505a an older permissive trigger file and directory are tightened")
    func tightensExistingInstall() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let dir = root + "/SimpleDictation"
        let file = dir + "/trigger"
        try FileManager.default.createDirectory(
            atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        FileManager.default.createFile(atPath: file, contents: nil, attributes: [.posixPermissions: 0o644])
        #expect(try mode(dir) == 0o755)
        #expect(try mode(file) == 0o644)

        let watcher = TriggerWatcher(path: file) { _ in }
        withExtendedLifetime(watcher) {}

        #expect(try mode(dir) == 0o700)
        #expect(try mode(file) == 0o600)
    }
}
