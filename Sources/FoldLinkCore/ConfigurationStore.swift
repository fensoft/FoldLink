import Foundation

public struct ConfigurationStore: Sendable {
    public let url: URL
    private let legacyURL: URL?
    private struct Document: Codable { var version: Int; var mounts: [SavedMount] }
    public init(url: URL? = nil, legacyURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.url = url ?? support.appendingPathComponent("FoldLink/mounts.json")
        self.legacyURL = legacyURL ?? (url == nil ? support.appendingPathComponent("BindMount/mounts.json") : nil)
    }
    public func load() throws -> [SavedMount] {
        if FileManager.default.fileExists(atPath: url.path) { return try read(url) }
        guard let legacyURL, FileManager.default.fileExists(atPath: legacyURL.path) else { return [] }
        let mounts = try read(legacyURL)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Move only validated documents. moveItem refuses to overwrite an existing destination.
        try FileManager.default.moveItem(at: legacyURL, to: url)
        return mounts
    }
    private func read(_ location: URL) throws -> [SavedMount] {
        let document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: location))
        guard document.version == 1 else { throw FoldLinkError("Unsupported configuration version \(document.version). File was left untouched: \(location.path)") }
        guard Set(document.mounts.map(\.id)).count == document.mounts.count else { throw FoldLinkError("Configuration contains duplicate identifiers: \(location.path)") }
        return document.mounts
    }
    public func save(_ mounts: [SavedMount]) throws {
        _ = try load() // Refuse to overwrite corrupt or unknown-version documents.
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(Document(version: 1, mounts: mounts)).write(to: url, options: .atomic)
    }
}
