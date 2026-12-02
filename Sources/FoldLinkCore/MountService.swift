import Foundation

public struct MountService: Sendable {
    public init() {}
    public func activeMounts() throws -> [MountRecord] {
        try SystemMounts.all().filter { $0.fileSystemType == FoldLinkInfo.fileSystemType }
    }
    public static func mountInvocation(_ record: MountRecord) -> CommandInvocation {
        // Encode the name so commas and option-like text in folder names stay literal.
        let name = Data(URL(fileURLWithPath: record.target).lastPathComponent.utf8).base64EncodedString()
        let options = (record.readOnly ? "rdonly" : "rw") + ",nosuid,nodev,foldlink_name=" + name
        return CommandInvocation(executable: "/sbin/mount", arguments: ["-F", "-t", FoldLinkInfo.fileSystemType, "-o", options, record.source, record.target])
    }
    public static func unmountInvocation(target: String, mounts: [MountRecord]) throws -> CommandInvocation {
        let target = PathValidator.canonical(target)
        guard let mounted = mounts.first(where: { PathValidator.canonical($0.target) == target }), mounted.fileSystemType == FoldLinkInfo.fileSystemType else {
            throw FoldLinkError("Target is not an active FoldLink filesystem: \(target)")
        }
        return CommandInvocation(executable: "/sbin/umount", arguments: [target])
    }
    public func mount(source: String, target: String, readOnly: Bool = false) async throws {
        let record = try PathValidator.validate(source: source, target: target, readOnly: readOnly, mounts: SystemMounts.all())
        try await execute(Self.mountInvocation(record))
    }
    public func unmount(target: String) async throws {
        try await execute(Self.unmountInvocation(target: target, mounts: SystemMounts.all()))
    }
    private func execute(_ invocation: CommandInvocation) async throws {
        let result = try await ProcessRunner.run(invocation)
        guard result.status == 0 else {
            let detail = [result.stderr, result.stdout].filter { !$0.isEmpty }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            throw FoldLinkError("\(invocation.executable) exited with status \(result.status). \(detail)\nCheck foldlink_bindmount doctor for extension setup. Busy mounts must be closed before unmounting.")
        }
    }
}
