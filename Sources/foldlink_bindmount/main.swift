import Foundation
import FoldLinkCore
import Darwin
import OSLog

func automount() async throws -> Int32 {
    let logger = Logger(subsystem: "io.github.foldlink.app", category: "automount")
    let service = MountService()
    // Login services and source volumes may take a moment to become available.
    for delay in [0, 5, 15] {
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        let failures = await Automounter.run(try ConfigurationStore().load(), activeMounts: { try SystemMounts.all() }, mount: {
            try await service.mount(source: $0.source, target: $0.target, readOnly: $0.readOnly)
        })
        if failures.isEmpty { logger.info("Automatic mounting completed"); return 0 }
        for failure in failures {
            let message = "\(failure.configuration.name): \(failure.message)"
            logger.error("Automatic mount failed: \(message)")
            if delay == 15 { FileHandle.standardError.write(Data("foldlink_bindmount: \(message)\n".utf8)) }
        }
    }
    return 1
}

func json<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}
func run() async -> Int32 {
    let command: CLICommand
    do { command = try CLICommand.parse(Array(CommandLine.arguments.dropFirst())) }
    catch { FileHandle.standardError.write(Data("foldlink_bindmount: \(error.localizedDescription)\n".utf8)); return 64 }
    do {
        let service = MountService()
        switch command {
        case .help: print(CLICommand.usage)
        case .version: print(FoldLinkInfo.version)
        case .automount: return try await automount()
        case let .mount(source, target, readOnly):
            try await service.mount(source: source, target: target, readOnly: readOnly)
            print("Mounted \(source) at \(target)\(readOnly ? " (read only)" : "")")
        case let .unmount(target): try await service.unmount(target: target); print("Unmounted \(target)")
        case let .list(asJSON):
            let mounts = try service.activeMounts()
            if asJSON { print(try json(mounts)) }
            else if mounts.isEmpty { print("No active FoldLink mounts.") }
            else { for mount in mounts { print("\(mount.source) → \(mount.target)\(mount.readOnly ? " (read only)" : "")") } }
        case let .doctor(asJSON):
            let report = await Diagnostics.report()
            if asJSON { print(try json(report)) }
            else {
                print("FoldLink \(report.version)\nmacOS 26+: \(report.supportedOS ? "yes" : "no")\nExtension installed: \(report.extensionInstalled ? "yes" : "no")\nExtension enabled: \(report.extensionEnabled ? "yes" : "no")\n\(report.message)")
            }
            return report.ready ? 0 : 1
        }
        return 0
    } catch { FileHandle.standardError.write(Data("foldlink_bindmount: \(error.localizedDescription)\n".utf8)); return 1 }
}
exit(await run())
