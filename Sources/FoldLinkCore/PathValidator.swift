import Foundation

public enum PathValidator {
    public static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path
    }
    public static func contains(_ parent: String, _ child: String) -> Bool {
        parent == child || child.hasPrefix(parent == "/" ? "/" : parent + "/")
    }
    public static func validate(source: String, target: String, readOnly: Bool = false, mounts: [MountRecord]) throws -> MountRecord {
        guard !source.isEmpty, !target.isEmpty, !source.utf8.contains(0), !target.utf8.contains(0) else {
            throw FoldLinkError("Source and target must be nonempty directory paths without NUL characters.")
        }
        let source = canonical(source), target = canonical(target)
        for path in [source, target] {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else {
                throw FoldLinkError("Directory does not exist: \(path)")
            }
        }
        guard !contains(source, target), !contains(target, source) else {
            throw FoldLinkError("Source and target must be separate directory trees.")
        }
        let mounts = mounts.map { MountRecord(source: canonical($0.source), target: canonical($0.target), readOnly: $0.readOnly, fileSystemType: $0.fileSystemType) }
        guard !mounts.contains(where: { contains(target, $0.target) }) else {
            throw FoldLinkError("Target is mounted or contains a mount: \(target)")
        }
        // A passthrough must not acquire mounted children, including another view of itself.
        guard !mounts.contains(where: { contains(source, $0.target) || contains(target, $0.source) }) else {
            throw FoldLinkError("This relationship could recursively traverse an existing mount.")
        }
        var backing = source
        var visited = Set<String>()
        for _ in 0...mounts.count {
            guard visited.insert(backing).inserted else { throw FoldLinkError("Mount relationship contains a cycle.") }
            guard !contains(backing, target), !contains(target, backing) else { throw FoldLinkError("Mount relationship would create recursion.") }
            guard let mapping = mounts.filter({ $0.fileSystemType == FoldLinkInfo.fileSystemType && contains($0.target, backing) }).max(by: { $0.target.count < $1.target.count }) else { break }
            backing = mapping.source + backing.dropFirst(mapping.target.count)
        }
        guard try FileManager.default.contentsOfDirectory(atPath: target).isEmpty else {
            throw FoldLinkError("Target must be empty; its contents were left untouched: \(target)")
        }
        return MountRecord(source: source, target: target, readOnly: readOnly)
    }
}
