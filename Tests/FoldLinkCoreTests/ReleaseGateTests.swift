import XCTest
@testable import FoldLinkCore

final class ReleaseGateTests: XCTestCase {
    func testReleaseRejectsFutureMinimumInEitherCLISliceBeforeSignatureChecks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("FoldLink.app/Contents")
        let ext = app.appendingPathComponent("Extensions/FoldLinkFS.appex/Contents")
        let agent = app.appendingPathComponent("Library/LaunchAgents/io.github.foldlink.automount.plist")
        for path in [app.appendingPathComponent("MacOS"), ext.appendingPathComponent("MacOS"), agent.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        }
        for path in [app.appendingPathComponent("Info.plist"), ext.appendingPathComponent("Info.plist"), agent] {
            let data = try PropertyListSerialization.data(fromPropertyList: ["LSMinimumSystemVersion": "26.0"], format: .xml, options: 0)
            try data.write(to: path)
        }
        let source = root.appendingPathComponent("main.c"), binary = root.appendingPathComponent("universal")
        try Data("int main(void) { return 0; }\n".utf8).write(to: source)
        let compiled = try await ProcessRunner.run(CommandInvocation(executable: "/usr/bin/xcrun", arguments: ["clang", "-arch", "arm64", "-arch", "x86_64", "-mmacosx-version-min=26.0", source.path, "-o", binary.path]))
        XCTAssertEqual(compiled.status, 0, compiled.stderr)
        for path in [app.appendingPathComponent("MacOS/FoldLinkApp"), ext.appendingPathComponent("MacOS/FoldLinkFS")] {
            try FileManager.default.copyItem(at: binary, to: path)
        }
        let checker = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/verify-release.sh")
        for architecture in ["arm64", "x86_64"] {
            let cli = app.appendingPathComponent("MacOS/foldlink_bindmount")
            try? FileManager.default.removeItem(at: cli)
            let changed = try await ProcessRunner.run(CommandInvocation(executable: "/usr/bin/xcrun", arguments: ["vtool", "-arch", architecture, "-set-build-version", "macos", "27.0", "27.0", "-replace", "-output", cli.path, binary.path]))
            XCTAssertEqual(changed.status, 0, changed.stderr)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
            let result = try await ProcessRunner.run(CommandInvocation(executable: "/bin/bash", arguments: [checker.path, app.deletingLastPathComponent().path]))
            XCTAssertNotEqual(result.status, 0)
            XCTAssertTrue(result.stderr.contains("Mach-O minimum must be 26.0"), "\(architecture): \(result.stderr)")
        }
    }
}
