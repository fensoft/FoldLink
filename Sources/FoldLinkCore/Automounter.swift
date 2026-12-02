import Foundation

public struct AutomountFailure: Sendable {
    public let configuration: SavedMount
    public let message: String
}

public enum Automounter {
    /// Attempt each opted-in configuration independently. Never replace an occupied target.
    public static func run(_ configurations: [SavedMount],
                           activeMounts: () throws -> [MountRecord],
                           mount: (SavedMount) async throws -> Void) async -> [AutomountFailure] {
        var failures: [AutomountFailure] = []
        for configuration in configurations where configuration.mountAtLogin {
            do {
                let target = PathValidator.canonical(configuration.target)
                if let existing = try activeMounts().first(where: { PathValidator.canonical($0.target) == target }) {
                    guard existing.fileSystemType == FoldLinkInfo.fileSystemType,
                          PathValidator.canonical(existing.source) == PathValidator.canonical(configuration.source) else {
                        throw FoldLinkError("Target is occupied by a different mount: \(configuration.target)")
                    }
                    // Leave a matching, manually established mount's access mode untouched.
                    continue
                }
                try await mount(configuration)
            } catch {
                failures.append(AutomountFailure(configuration: configuration, message: error.localizedDescription))
            }
        }
        return failures
    }
}
