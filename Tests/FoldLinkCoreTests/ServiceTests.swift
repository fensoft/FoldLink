import XCTest
import Darwin
@testable import FoldLinkCore

final class ServiceTests: XCTestCase {
    func testLegacyConfigurationMovesWithoutChangingItsBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("old/mounts.json")
        let new = root.appendingPathComponent("FoldLink/mounts.json")
        let expected = [SavedMount(name: "My folders", source: "/src", target: "/dst", mountAtLogin: true)]
        try ConfigurationStore(url: old).save(expected)
        let bytes = try Data(contentsOf: old)
        let store = ConfigurationStore(url: new, legacyURL: old)
        XCTAssertEqual(try store.load(), expected)
        XCTAssertEqual(try Data(contentsOf: new), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(try store.load(), expected)
    }
    func testExistingNewConfigurationWinsOverLegacyConfiguration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = root.appendingPathComponent("old.json"), new = root.appendingPathComponent("new.json")
        let previous = [SavedMount(name: "Old")], current = [SavedMount(name: "New")]
        try ConfigurationStore(url: old).save(previous)
        try ConfigurationStore(url: new).save(current)
        XCTAssertEqual(try ConfigurationStore(url: new, legacyURL: old).load(), current)
        XCTAssertEqual(try ConfigurationStore(url: old).load(), previous)
    }
    func testInvalidLegacyConfigurationIsLeftUntouched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let old = root.appendingPathComponent("old.json"), new = root.appendingPathComponent("new.json")
        for bytes in [Data("broken".utf8), Data("{\"version\":99,\"mounts\":[]}".utf8)] {
            try bytes.write(to: old)
            XCTAssertThrowsError(try ConfigurationStore(url: new, legacyURL: old).load())
            XCTAssertEqual(try Data(contentsOf: old), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
        }
    }
    func testStartupPreferenceSurvivesConfigurationRoundtrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{\"version\":1,\"mounts\":[{\"id\":\"11111111-1111-1111-1111-111111111111\",\"name\":\"Code\",\"source\":\"/src\",\"target\":\"/target\",\"readOnly\":false,\"mountAtLogin\":true}]}".utf8).write(to: url)
        let store = ConfigurationStore(url: url)
        try store.save(store.load())
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let mounts = try XCTUnwrap(document["mounts"] as? [[String: Any]])
        XCTAssertEqual(mounts.first?["mountAtLogin"] as? Bool, true)
    }
    func testSystemMountRecordDecodesLocalSourceURLWithoutChangingOtherFilesystems() {
        func entry(source: String, type: String) -> statfs {
            var value = statfs()
            withUnsafeMutableBytes(of: &value.f_mntfromname) { $0.copyBytes(from: source.utf8CString.map { UInt8(bitPattern: $0) }) }
            withUnsafeMutableBytes(of: &value.f_fstypename) { $0.copyBytes(from: type.utf8CString.map { UInt8(bitPattern: $0) }) }
            return value
        }
        XCTAssertEqual(SystemMounts.record(from: entry(source: "file:///Users/example/a%20b/%E7%9B%AE%E6%A0%87%23/", type: "foldlink")).source, "/Users/example/a b/目标#")
        XCTAssertEqual(SystemMounts.record(from: entry(source: "file:///Users/example/literal%2520/", type: "foldlink")).source, "/Users/example/literal%20")
        XCTAssertEqual(SystemMounts.record(from: entry(source: "server:/share", type: "nfs")).source, "server:/share")
        XCTAssertEqual(SystemMounts.record(from: entry(source: "/Users/example/source", type: "foldlink")).source, "/Users/example/source")
    }
    func testMountArgumentsStayLiteralAndReadOnlyIsExplicit() {
        let command = MountService.mountInvocation(MountRecord(source: "/a b/$(touch bad)", target: "/目标", readOnly: true))
        XCTAssertEqual(command.executable, "/sbin/mount")
        XCTAssertEqual(command.arguments, ["-F", "-t", "foldlink", "-o", "rdonly,nosuid,nodev,foldlink_name=55uu5qCH", "/a b/$(touch bad)", "/目标"])
    }
    func testForeignMountCannotBeUnmounted() {
        XCTAssertThrowsError(try MountService.unmountInvocation(target: "/target", mounts: [MountRecord(source: "disk", target: "/target", fileSystemType: "apfs")]))
        XCTAssertThrowsError(try MountService.unmountInvocation(target: "/missing", mounts: []))
    }
    func testUnmountUsesCanonicalTargetAndNeverForces() throws {
        let command = try MountService.unmountInvocation(target: "/target", mounts: [MountRecord(source: "/source", target: "/target")])
        XCTAssertEqual(command.executable, "/sbin/umount")
        XCTAssertEqual(command.arguments, ["/target"])
    }
    func testProcessCapturesStderrAndFailureStatus() async throws {
        let result = try await ProcessRunner.run(CommandInvocation(executable: "/bin/ls", arguments: ["/foldlink-does-not-exist-\(UUID())"]))
        XCTAssertNotEqual(result.status, 0)
        XCTAssertFalse(result.stderr.isEmpty)
    }
    func testProcessDrainsLargeOutputWithoutPipeDeadlock() async throws {
        let result = try await ProcessRunner.run(CommandInvocation(executable: "/usr/bin/seq", arguments: ["1", "30000"]))
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.stdout.hasSuffix("30000\n"))
    }
    func testConfigurationRoundtripAndRefusesFutureSchema() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mounts.json")
        let store = ConfigurationStore(url: url)
        XCTAssertEqual(try store.load(), [])
        let saved = [SavedMount(name: "Code", source: "/src", target: "/target", readOnly: true)]
        try store.save(saved)
        XCTAssertEqual(try store.load(), saved)
        let future = Data("{\"version\":99,\"mounts\":[]}".utf8)
        try future.write(to: url)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.save(saved))
        XCTAssertEqual(try Data(contentsOf: url), future)
    }
    func testCorruptConfigurationIsNotSilentlyOverwritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("broken".utf8).write(to: url)
        let store = ConfigurationStore(url: url)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.save([]))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "broken")
    }
    func testJSONRoundTripPreservesMountPathsAndReadOnly() throws {
        let records = [MountRecord(source: "/source space", target: "/目标", readOnly: true)]
        let data = try JSONEncoder().encode(records)
        XCTAssertEqual(try JSONDecoder().decode([MountRecord].self, from: data), records)
    }
}
