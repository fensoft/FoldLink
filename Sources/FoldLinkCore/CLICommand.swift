import Foundation

public enum CLICommand: Equatable {
    case help, version, automount
    case mount(source: String, target: String, readOnly: Bool)
    case unmount(target: String)
    case list(json: Bool)
    case doctor(json: Bool)

    public static func parse(_ args: [String]) throws -> CLICommand {
        guard let command = args.first else { return .help }
        let tail = Array(args.dropFirst())
        switch (command, tail) {
        case ("--help", []), ("-h", []), ("help", []): return .help
        case ("--version", []): return .version
        case ("automount", []): return .automount
        case ("mount", _):
            var positional: [String] = [], readOnly = false, flags = true
            for arg in tail {
                if flags && arg == "--" { flags = false }
                else if flags && arg == "--read-only" {
                    guard !readOnly else { throw FoldLinkError("Duplicate --read-only option.") }
                    readOnly = true
                } else if flags && arg.hasPrefix("-") { throw FoldLinkError("Unknown mount option: \(arg)") }
                else { positional.append(arg) }
            }
            guard positional.count == 2 else { throw FoldLinkError("Usage: foldlink_bindmount mount SOURCE TARGET [--read-only]") }
            return .mount(source: positional[0], target: positional[1], readOnly: readOnly)
        case ("unmount", _) where tail.count == 1 && !tail[0].hasPrefix("-"): return .unmount(target: tail[0])
        case ("list", []) : return .list(json: false)
        case ("list", ["--json"]) : return .list(json: true)
        case ("doctor", []) : return .doctor(json: false)
        case ("doctor", ["--json"]) : return .doctor(json: true)
        default: throw FoldLinkError("Invalid arguments. Run foldlink_bindmount --help for usage.")
        }
    }
    public static let usage = """
    Usage: foldlink_bindmount COMMAND
      mount SOURCE TARGET [--read-only]  Mount an existing source at an empty directory
      unmount TARGET                    Unmount a FoldLink volume (never forces)
      list [--json]                     Show active FoldLink volumes
      doctor [--json]                   Check extension installation and enablement
      automount                         Mount saved configurations enabled for login
      --help                            Show this help
      --version                         Show version
    Requires macOS 26+, FoldLink.app installed and its filesystem extension enabled.
    Exit codes: 0 success, 1 operation/setup error, 64 invalid arguments.
    """
}
