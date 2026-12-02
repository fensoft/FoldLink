import XCTest
@testable import FoldLinkCore

final class AutomountTests: XCTestCase {
    func testSavedConfigurationMatchesBothSourceAndTarget() {
        let configuration = SavedMount(name: "Second", source: "/second", target: "/target")
        XCTAssertFalse(configuration.matches(MountRecord(source: "/first", target: "/target")))
        XCTAssertTrue(configuration.matches(MountRecord(source: "/second", target: "/target")))
        XCTAssertFalse(configuration.matches(MountRecord(source: "/second", target: "/elsewhere")))
    }
    func testUnreadableMountTableNeverAttemptsAMount() async {
        let configuration = SavedMount(name: "Code", source: "/s", target: "/t", mountAtLogin: true)
        var attempted = false
        let failures = await Automounter.run([configuration], activeMounts: { throw FoldLinkError("Mount table unavailable") }, mount: { _ in attempted = true })
        XCTAssertFalse(attempted)
        XCTAssertEqual(failures.map { $0.configuration.id }, [configuration.id])
    }
    func testOldSavedConfigurationDefaultsToManualMounting() throws {
        let data = Data("{\"id\":\"11111111-1111-1111-1111-111111111111\",\"name\":\"Code\",\"source\":\"/src\",\"target\":\"/target\",\"readOnly\":false}".utf8)
        XCTAssertFalse(try JSONDecoder().decode(SavedMount.self, from: data).mountAtLogin)
    }
    func testAutomountCLIRejectsUnexpectedArguments() throws {
        XCTAssertEqual(try CLICommand.parse(["automount"]), .automount)
        XCTAssertThrowsError(try CLICommand.parse(["automount", "extra"]))
    }
    func testMountsOnlyOptedInConfigurationsAndSkipsExistingView() async {
        let manual = SavedMount(name: "Manual", source: "/s1", target: "/t1")
        let existing = SavedMount(name: "Existing", source: "/s2", target: "/t2", mountAtLogin: true)
        let pending = SavedMount(name: "Pending", source: "/s3", target: "/t3", readOnly: true, mountAtLogin: true)
        var attempted: [SavedMount] = []
        let failures = await Automounter.run([manual, existing, pending], activeMounts: { [MountRecord(source: "/s2", target: "/t2")] }, mount: { attempted.append($0) })
        XCTAssertTrue(failures.isEmpty)
        XCTAssertEqual(attempted, [pending])
    }
    func testOccupiedTargetIsPreservedAndAnotherConfigurationStillMounts() async {
        let foreign = SavedMount(name: "Foreign", source: "/s1", target: "/t1", mountAtLogin: true)
        let wrongSource = SavedMount(name: "Wrong source", source: "/s2", target: "/t2", mountAtLogin: true)
        let pending = SavedMount(name: "Pending", source: "/s3", target: "/t3", mountAtLogin: true)
        var attempted: [SavedMount] = []
        let failures = await Automounter.run([foreign, wrongSource, pending], activeMounts: {
            [MountRecord(source: "disk", target: "/t1", fileSystemType: "apfs"), MountRecord(source: "/other", target: "/t2")]
        }, mount: { attempted.append($0) })
        XCTAssertEqual(attempted, [pending])
        XCTAssertEqual(failures.map { $0.configuration.id }, [foreign.id, wrongSource.id])
    }
    func testMountFailureDoesNotStopRemainingMounts() async {
        let first = SavedMount(name: "Missing", source: "/s1", target: "/t1", mountAtLogin: true)
        let second = SavedMount(name: "Ready", source: "/s2", target: "/t2", mountAtLogin: true)
        var attempted: [UUID] = []
        let failures = await Automounter.run([first, second], activeMounts: { [] }, mount: {
            attempted.append($0.id)
            if $0.id == first.id { throw FoldLinkError("Unavailable source") }
        })
        XCTAssertEqual(attempted, [first.id, second.id])
        XCTAssertEqual(failures.map { $0.configuration.id }, [first.id])
        XCTAssertTrue(failures.first?.message.contains("Unavailable source") == true)
    }
    func testRefreshesMountTableBetweenConfigurationsWithSameTarget() async {
        let first = SavedMount(name: "First", source: "/s1", target: "/t", mountAtLogin: true)
        let second = SavedMount(name: "Second", source: "/s2", target: "/t", mountAtLogin: true)
        var active: [MountRecord] = []
        var attempted: [UUID] = []
        let failures = await Automounter.run([first, second], activeMounts: { active }, mount: {
            attempted.append($0.id)
            active.append(MountRecord(source: $0.source, target: $0.target))
        })
        XCTAssertEqual(attempted, [first.id])
        XCTAssertEqual(failures.map { $0.configuration.id }, [second.id])
    }
}
