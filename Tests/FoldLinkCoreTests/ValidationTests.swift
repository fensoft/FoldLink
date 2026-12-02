import XCTest
@testable import FoldLinkCore

final class ValidationTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for path in ["source", "target", "source/sub", "target-sibling"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func path(_ name: String) -> String { root.appendingPathComponent(name).path }
    func testAcceptsSiblingDirectoriesAndPreservesReadOnly() throws {
        let record = try PathValidator.validate(source: path("source"), target: path("target"), readOnly: true, mounts: [])
        XCTAssertEqual(record.source, URL(fileURLWithPath: path("source")).resolvingSymlinksInPath().path)
        XCTAssertTrue(record.readOnly)
    }
    func testRejectsIdenticalAndAncestralPaths() {
        for target in ["source", "source/sub"] {
            XCTAssertThrowsError(try PathValidator.validate(source: path("source"), target: path(target), mounts: []))
        }
        XCTAssertThrowsError(try PathValidator.validate(source: path("source/sub"), target: path("source"), mounts: []))
    }
    func testRejectsSymlinkAliasesAndMissingDirectories() throws {
        try FileManager.default.createSymbolicLink(atPath: path("alias"), withDestinationPath: path("source"))
        XCTAssertThrowsError(try PathValidator.validate(source: path("source"), target: path("alias"), mounts: []))
        XCTAssertThrowsError(try PathValidator.validate(source: path("missing"), target: path("target"), mounts: []))
    }
    func testRejectsNonemptyTargetWithoutDeletingContents() throws {
        let file = root.appendingPathComponent("target/keep")
        try Data("keep".utf8).write(to: file)
        XCTAssertThrowsError(try PathValidator.validate(source: path("source"), target: path("target"), mounts: []))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep")
    }
    func testDoesNotConfuseSiblingPrefixes() throws {
        _ = try PathValidator.validate(source: path("target-sibling"), target: path("target"), mounts: [])
    }
    func testRejectsOccupiedTargetAndCrossMountCycle() {
        let existing = MountRecord(source: path("target"), target: path("source"), readOnly: false)
        XCTAssertThrowsError(try PathValidator.validate(source: path("source"), target: path("target"), mounts: [existing]))
        XCTAssertThrowsError(try PathValidator.validate(source: path("target-sibling"), target: path("source"), mounts: [existing]))
    }
    func testRejectsTargetContainingAnotherMount() throws {
        let nested = MountRecord(source: path("source"), target: path("target/nested"), readOnly: false)
        XCTAssertThrowsError(try PathValidator.validate(source: path("source"), target: path("target"), mounts: [nested]))
    }
    func testCLIParsingRetainsLiteralPaths() throws {
        XCTAssertEqual(try CLICommand.parse(["mount", "/a b/$(touch bad)", "/目标", "--read-only"]), .mount(source: "/a b/$(touch bad)", target: "/目标", readOnly: true))
        XCTAssertEqual(try CLICommand.parse(["list", "--json"]), .list(json: true))
        for args in [["mount"], ["unmount"], ["wat"], ["list", "--bad"], ["mount", "a", "b", "extra"]] {
            XCTAssertThrowsError(try CLICommand.parse(args))
        }
    }
    func testRejectsFirmlinkAliasesOfAncestralPaths() throws {
        let workspace = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = workspace.appendingPathComponent(".build/firmlink-\(UUID())")
        try FileManager.default.createDirectory(at: fixture.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let source = fixture.path
        let alias = "/System/Volumes/Data" + source
        guard FileManager.default.fileExists(atPath: alias) else { throw XCTSkip("Data-volume alias unavailable") }
        XCTAssertThrowsError(try PathValidator.validate(source: source, target: alias + "/sub", mounts: []))
    }
    func testRejectsCaseAliasesOfAncestralPaths() throws {
        let alias = path("SOURCE/sub")
        guard FileManager.default.fileExists(atPath: alias) else { throw XCTSkip("Case-sensitive backing filesystem") }
        XCTAssertThrowsError(try PathValidator.validate(source: path("source"), target: alias, mounts: []))
    }

}
