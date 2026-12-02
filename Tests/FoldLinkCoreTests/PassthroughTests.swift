import XCTest
import FSKit
@testable import FoldLinkFS

final class PassthroughTests: XCTestCase {
    func testReadOnlyModeAtCreationRetainsOriginalWriteAccessUntilClose() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let attrs = FSItem.SetAttributesRequest(); attrs.mode = 0o444
        var result: FSItem?; var failure: Error?
        volume.createItem(named: FSFileName(string: "git-object"), type: .file, inDirectory: volume.rootItem, attributes: attrs) { result = $0; failure = $2 }
        XCTAssertNil(failure); let item = try XCTUnwrap(result)
        volume.openItem(item, modes: [.write]) { failure = $0 }
        XCTAssertNil(failure, "open(O_CREAT|O_WRONLY, 0444) must retain creation access")
        volume.write(contents: Data("object".utf8), to: item, at: 0) { count, error in XCTAssertEqual(count, 6); failure = error }
        XCTAssertNil(failure)
        volume.closeItem(item, modes: []) { failure = $0 }; XCTAssertNil(failure)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("git-object")), Data("object".utf8))
        XCTAssertEqual(try volume.node(item).info().st_mode & 0o777, 0o444)
        volume.openItem(item, modes: [.write]) { failure = $0 }
        XCTAssertEqual((failure as? POSIXError)?.code, .EACCES, "creation access must end on close")
    }
    func testPreallocationPreservesContentsAndLogicalSize() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let item = try lookup(volume, "original")
        var allocated = 0; var failure: Error?
        // FSKit requires ignoring the supplied offset for .fromEOF requests.
        volume.preallocateSpace(for: item, at: off_t.min, length: 65536, flags: [.fromEOF, .all, .persist, .contiguous]) { allocated = $0; failure = $1 }
        XCTAssertNil(failure); XCTAssertGreaterThanOrEqual(allocated, 65536)
        volume.closeItem(item, modes: []) { failure = $0 }
        XCTAssertNil(failure)
        XCTAssertGreaterThanOrEqual(try volume.node(item).info().st_blocks * 512, 65536)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("original")), Data("hello".utf8))
        let attrs = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("original").path)
        XCTAssertEqual((attrs[.size] as? NSNumber)?.intValue, 5)
    }
    func testPreallocationRejectsReadOnlyAndUnsupportedRequests() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let item = try lookup(volume, "original")
        for (offset, length, flags, expected) in [(off_t(0), -1, FSVolume.PreallocateFlags.fromEOF, POSIXErrorCode.EINVAL),
                                                (0, 1, [], .ENOTSUP),
                                                (0, 1, FSVolume.PreallocateFlags(rawValue: 1), .EINVAL)] {
            var failure: Error?
            volume.preallocateSpace(for: item, at: offset, length: length, flags: flags) { count, error in
                XCTAssertEqual(count, 0); failure = error
            }
            XCTAssertEqual((failure as? POSIXError)?.code, expected)
        }
        let readOnly = try FoldLinkVolume(rootPath: root.path, readOnly: true)
        var failure: Error?
        readOnly.preallocateSpace(for: try lookup(readOnly, "original"), at: 0, length: 65536, flags: [.fromEOF]) { _, error in failure = error }
        XCTAssertEqual((failure as? POSIXError)?.code, .EROFS)
    }
    func testDefaultVolumeNamePreservesFolderName() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        XCTAssertEqual(volume.name.string, root.lastPathComponent)
    }
    func testActivationUsesLiteralTargetNameAndReadOnlyOptions() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        // "目标, ro" is a folder name, not another mount option.
        try volume.applyActivationOptions(["-o", "foldlink_name=55uu5qCHLCBybw==", "-o", "nosuid,nodev"])
        XCTAssertEqual(volume.name.string, "目标, ro")
        XCTAssertFalse(volume.readOnly)
        try volume.applyActivationOptions(["-o", "rdonly,nosuid,nodev"])
        XCTAssertThrowsError(try volume.requireWritable()) { XCTAssertEqual(($0 as? POSIXError)?.code, .EROFS) }
        try volume.applyActivationOptions(["-o", "rw"])
        XCTAssertTrue(volume.readOnly)
    }
    func testActivationRejectsMalformedVolumeNames() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        for encoded in ["!invalid!", "", "Lw==", "AA=="] {
            XCTAssertThrowsError(try volume.applyActivationOptions(["-o", "foldlink_name=" + encoded]))
        }
    }
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: root.appendingPathComponent("original"))
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func lookup(_ volume: FoldLinkVolume, _ name: String) throws -> FSItem {
        var result: FSItem?; var failure: Error?
        volume.lookupItem(named: FSFileName(string: name), inDirectory: volume.rootItem) { result = $0; failure = $2 }
        if let failure { throw failure }; return try XCTUnwrap(result)
    }
    func testWriteRenameAndUnlinkPreserveOpenDescriptor() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let item = try lookup(volume, "original")
        var failure: Error?
        volume.openItem(item, modes: [.read, .write]) { failure = $0 }; XCTAssertNil(failure)
        volume.renameItem(item, inDirectory: volume.rootItem, named: FSFileName(string: "original"), to: FSFileName(string: "renamed"), inDirectory: volume.rootItem, overItem: nil) { _, e in failure = e }; XCTAssertNil(failure)
        volume.removeItem(item, named: FSFileName(string: "renamed"), fromDirectory: volume.rootItem) { failure = $0 }; XCTAssertNil(failure)
        var written = 0
        volume.write(contents: Data("world".utf8), to: item, at: 0) { written = $0; failure = $1 }
        XCTAssertNil(failure); XCTAssertEqual(written, 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("renamed").path))
    }
    func testReadOnlyDeniesWriteCreateAndMetadataChanges() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: true)
        let item = try lookup(volume, "original")
        var failure: Error?
        volume.write(contents: Data("bad".utf8), to: item, at: 0) { _, e in failure = e }
        XCTAssertEqual((failure as? POSIXError)?.code, .EROFS)
        let attrs = FSItem.SetAttributesRequest(); attrs.mode = 0o600
        volume.createItem(named: FSFileName(string: "bad"), type: .file, inDirectory: volume.rootItem, attributes: attrs) { _, _, e in failure = e }
        XCTAssertEqual((failure as? POSIXError)?.code, .EROFS)
        volume.setAttributes(attrs, on: item) { _, e in failure = e }
        XCTAssertEqual((failure as? POSIXError)?.code, .EROFS)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("original"), encoding: .utf8), "hello")
    }
    func testCreateSymlinkAndHardLink() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let attrs = FSItem.SetAttributesRequest(); attrs.mode = 0o777
        var failure: Error?; var symlink: FSItem?
        volume.createSymbolicLink(named: FSFileName(string: "symbolic"), inDirectory: volume.rootItem, attributes: attrs, linkContents: FSFileName(string: "original")) { item, _, e in symlink = item; failure = e }
        XCTAssertNil(failure); XCTAssertNotNil(symlink)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("symbolic").path), "original")
        let item = try lookup(volume, "original")
        volume.createLink(to: item, named: FSFileName(string: "hard"), inDirectory: volume.rootItem) { _, e in failure = e }
        XCTAssertNil(failure)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("hard"), encoding: .utf8), "hello")
    }
    func testTruncationAndExtendedAttributes() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let item = try lookup(volume, "original")
        let attrs = FSItem.SetAttributesRequest(); attrs.size = 2
        var failure: Error?
        volume.setAttributes(attrs, on: item) { _, e in failure = e }; XCTAssertNil(failure)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("original"), encoding: .utf8), "he")
        volume.setXattr(named: FSFileName(string: "io.foldlink.test"), to: Data("value".utf8), on: item, policy: .alwaysSet) { failure = $0 }
        XCTAssertNil(failure)
        var value: Data?
        volume.getXattr(named: FSFileName(string: "io.foldlink.test"), of: item) { value = $0; failure = $1 }
        XCTAssertNil(failure); XCTAssertEqual(value, Data("value".utf8))
    }
    func testRejectsPathComponentsThatEscapeRoot() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        var failure: Error?
        volume.lookupItem(named: FSFileName(string: "../outside"), inDirectory: volume.rootItem) { _, _, e in failure = e }
        XCTAssertEqual((failure as? POSIXError)?.code, .EINVAL)
    }
    func testCreatingNestedDirectoryAcceptsCreationTypeAndMode() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let attrs = FSItem.SetAttributesRequest(); attrs.type = .directory; attrs.mode = 0o755
        var result: FSItem?; var failure: Error?
        volume.createItem(named: FSFileName(string: "subdir"), type: .directory, inDirectory: volume.rootItem, attributes: attrs) { result = $0; failure = $2 }
        XCTAssertNil(failure)
        let directory = try XCTUnwrap(result)
        let fileAttrs = FSItem.SetAttributesRequest(); fileAttrs.mode = 0o640; fileAttrs.type = .file
        volume.createItem(named: FSFileName(string: "nested"), type: .file, inDirectory: directory, attributes: fileAttrs) { result = $0; failure = $2 }
        XCTAssertNil(failure)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("subdir/nested").path))
    }
    func testEnumerationCanVisitManyItemsWithoutRetainingDescriptors() throws {
        for index in 0..<200 { try Data().write(to: root.appendingPathComponent("entry-\(index)")) }
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let before = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        var names = Set<Data>()
        try volume.walkDirectory(volume.rootItem, startingAt: FSDirectoryCookie(0), includeAttributes: true) { name, _, _, _, attributes in
            names.insert(name.data); XCTAssertNotNil(attributes); return true
        }
        XCTAssertEqual(names.count, 201)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count, before)
    }
    func testEnumerationIncludesFIFOWithoutFailingRegularFiles() throws {
        XCTAssertEqual(mkfifo(root.appendingPathComponent("pipe").path, 0o600), 0)
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        var names: [String: FSItem.ItemType] = [:]
        try volume.walkDirectory(volume.rootItem, startingAt: FSDirectoryCookie(0), includeAttributes: true) { name, type, _, _, _ in
            names[name.string!] = type; return true
        }
        XCTAssertEqual(names["pipe"], .fifo)
        XCTAssertEqual(names["original"], .file)
    }
    func testDirectoryPaginationMakesProgressWithoutLosingEntries() throws {
        for index in 0..<12 { try Data().write(to: root.appendingPathComponent("entry-\(index)")) }
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        var cookie = FSDirectoryCookie(0), names = Set<Data>()
        for _ in 0..<20 {
            var accepted = 0
            try volume.walkDirectory(volume.rootItem, startingAt: cookie, includeAttributes: false) { name, _, _, next, _ in
                guard accepted < 2 else { return false }
                XCTAssertTrue(names.insert(name.data).inserted, "Directory entry repeated")
                accepted += 1; cookie = next; return true
            }
            if accepted == 0 { break }
        }
        XCTAssertEqual(names.count, 15)
    }
    func testFailedCreationDoesNotLeakDescriptors() throws {
        let volume = try FoldLinkVolume(rootPath: root.path, readOnly: false)
        let before = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        let attrs = FSItem.SetAttributesRequest(); attrs.changeTime = timespec(tv_sec: 1, tv_nsec: 0)
        for index in 0..<20 {
            var failure: Error?
            volume.createItem(named: FSFileName(string: "failed-\(index)"), type: .file, inDirectory: volume.rootItem, attributes: attrs) { _, _, e in failure = e }
            XCTAssertEqual((failure as? POSIXError)?.code, .ENOTSUP)
            volume.createSymbolicLink(named: FSFileName(string: "link-\(index)"), inDirectory: volume.rootItem, attributes: attrs, linkContents: FSFileName(string: "original")) { _, _, e in failure = e }
            XCTAssertEqual((failure as? POSIXError)?.code, .ENOTSUP)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count, before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["original"])
    }

}
