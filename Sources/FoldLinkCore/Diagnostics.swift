import Foundation
import FSKit

public struct DiagnosticReport: Codable, Sendable {
    public var version: String
    public var supportedOS: Bool
    public var extensionInstalled: Bool
    public var extensionEnabled: Bool
    public var extensionPath: String?
    public var message: String
    public var ready: Bool { supportedOS && extensionInstalled && extensionEnabled }
}
public enum Diagnostics {
    public static func report() async -> DiagnosticReport {
        var result = DiagnosticReport(version: FoldLinkInfo.version, supportedOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26, extensionInstalled: false, extensionEnabled: false, message: "Install FoldLink.app in Applications, open it once, then enable FoldLink in System Settings > General > Login Items & Extensions > File System Extensions.")
        do {
            let extensions = try await FSClient.shared.installedExtensions
            if let module = extensions.first(where: { $0.bundleIdentifier == FoldLinkInfo.extensionIdentifier }) {
                result.extensionInstalled = true; result.extensionEnabled = module.isEnabled; result.extensionPath = module.url.path
                if module.isEnabled { result.message = "Extension installed and enabled. Actual mounts still require access to the selected source and target." }
            }
        } catch { result.message = "Could not query FSKit: \(error.localizedDescription). " + result.message }
        return result
    }
}
