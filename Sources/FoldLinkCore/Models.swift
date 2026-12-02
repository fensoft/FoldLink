import Foundation

public enum FoldLinkInfo {
    public static let version = "0.1.0"
    public static let fileSystemType = "foldlink"
    public static let extensionIdentifier = "io.github.foldlink.app.filesystem"
}

public struct FoldLinkError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct MountRecord: Codable, Equatable, Identifiable, Sendable {
    public var source: String
    public var target: String
    public var readOnly: Bool
    public var fileSystemType: String
    public var id: String { target }
    public init(source: String, target: String, readOnly: Bool = false, fileSystemType: String = FoldLinkInfo.fileSystemType) {
        self.source = source; self.target = target; self.readOnly = readOnly; self.fileSystemType = fileSystemType
    }
}

public struct SavedMount: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var source: String
    public var target: String
    public var readOnly: Bool
    public var mountAtLogin: Bool
    public func matches(_ mount: MountRecord) -> Bool {
        mount.fileSystemType == FoldLinkInfo.fileSystemType &&
        PathValidator.canonical(source) == PathValidator.canonical(mount.source) &&
        PathValidator.canonical(target) == PathValidator.canonical(mount.target)
    }
    public init(id: UUID = UUID(), name: String, source: String = "", target: String = "", readOnly: Bool = false, mountAtLogin: Bool = false) {
        self.id = id; self.name = name; self.source = source; self.target = target; self.readOnly = readOnly
        self.mountAtLogin = mountAtLogin
    }
    private enum CodingKeys: String, CodingKey { case id, name, source, target, readOnly, mountAtLogin }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        source = try values.decode(String.self, forKey: .source)
        target = try values.decode(String.self, forKey: .target)
        readOnly = try values.decode(Bool.self, forKey: .readOnly)
        mountAtLogin = try values.decodeIfPresent(Bool.self, forKey: .mountAtLogin) ?? false
    }
}
