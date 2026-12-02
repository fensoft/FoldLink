import Foundation

public struct CommandInvocation: Sendable {
    public var executable: String
    public var arguments: [String]
    public init(executable: String, arguments: [String]) { self.executable = executable; self.arguments = arguments }
}
public struct CommandResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
}
public enum ProcessRunner {
    public static func run(_ invocation: CommandInvocation) async throws -> CommandResult {
        try await Task.detached {
            // File-backed output avoids pipe buffer deadlocks for either output stream.
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("foldlink-\(UUID())")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let outURL = directory.appendingPathComponent("stdout"), errURL = directory.appendingPathComponent("stderr")
            FileManager.default.createFile(atPath: outURL.path, contents: nil)
            FileManager.default.createFile(atPath: errURL.path, contents: nil)
            let output = try FileHandle(forWritingTo: outURL), error = try FileHandle(forWritingTo: errURL)
            defer { try? output.close(); try? error.close() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: invocation.executable)
            process.arguments = invocation.arguments
            process.standardOutput = output; process.standardError = error
            process.standardInput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return CommandResult(status: process.terminationStatus,
                                 stdout: String(decoding: try Data(contentsOf: outURL), as: UTF8.self),
                                 stderr: String(decoding: try Data(contentsOf: errURL), as: UTF8.self))
        }.value
    }
}
