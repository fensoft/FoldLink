import Foundation
import SwiftUI
import AppKit
import FoldLinkCore
import ServiceManagement

@MainActor
final class MountModel: ObservableObject {
    @Published var saved: [SavedMount] = []
    @Published var active: [MountRecord] = []
    @Published var diagnostics: DiagnosticReport?
    @Published var error: String?
    @Published var busy = false
    @Published var configurationReadable = false
    @Published var loginMountStatus: SMAppService.Status = .notRegistered
    private let store = ConfigurationStore()
    private let service = MountService()
    private let loginService = SMAppService.agent(plistName: "io.github.foldlink.automount.plist")

    func load() async {
        do { saved = try store.load(); configurationReadable = true }
        catch { self.error = "Could not read saved mounts: \(error.localizedDescription)" }
        await refresh()
    }
    func refresh() async {
        do { active = try service.activeMounts() }
        catch { self.error = error.localizedDescription }
        diagnostics = await Diagnostics.report()
        loginMountStatus = loginService.status
    }
    func mounted(at target: String) -> MountRecord? {
        guard !target.isEmpty else { return nil }
        return active.first { PathValidator.canonical($0.target) == PathValidator.canonical(target) }
    }
    func save(_ mount: SavedMount) {
        do {
            guard configurationReadable else { throw FoldLinkError("Saved configuration could not be loaded. Repair the configuration file before saving.") }
            guard !mount.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FoldLinkError("Enter a name for this configuration.") }
            let validated = try PathValidator.validate(source: mount.source, target: mount.target, readOnly: mount.readOnly, mounts: SystemMounts.all())
            var mount = mount; mount.source = validated.source; mount.target = validated.target
            var next = saved
            if let index = next.firstIndex(where: { $0.id == mount.id }) { next[index] = mount } else { next.append(mount) }
            try persist(next)
        } catch { self.error = error.localizedDescription }
    }
    func remove(_ mount: SavedMount) {
        do { try persist(saved.filter { $0.id != mount.id }) }
        catch { self.error = error.localizedDescription }
    }
    private func persist(_ next: [SavedMount]) throws {
        try store.save(next)
        saved = next
        do { try synchronizeLoginService() }
        catch { throw FoldLinkError("Configuration saved, but background mounting could not be updated: \(error.localizedDescription)") }
    }
    private func synchronizeLoginService() throws {
        defer { loginMountStatus = loginService.status }
        if saved.contains(where: \.mountAtLogin) {
            if loginService.status == .notRegistered || loginService.status == .notFound { try loginService.register() }
        } else if loginService.status == .enabled || loginService.status == .requiresApproval {
            try loginService.unregister()
        }
    }
    func enableLoginMounts() {
        do { try synchronizeLoginService() }
        catch { self.error = "Could not enable background mounting: \(error.localizedDescription)" }
    }
    func setMountAtLogin(_ enabled: Bool, for mount: SavedMount) {
        do {
            guard configurationReadable, let index = saved.firstIndex(where: { $0.id == mount.id }) else {
                throw FoldLinkError("Saved configuration could not be loaded.")
            }
            var next = saved
            next[index].mountAtLogin = enabled
            try persist(next)
        } catch { self.error = error.localizedDescription }
    }
    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
    func mount(_ draft: SavedMount) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { try await service.mount(source: draft.source, target: draft.target, readOnly: draft.readOnly) }
        catch { self.error = error.localizedDescription }
        await refresh()
    }
    func unmount(_ target: String) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { try await service.unmount(target: target) }
        catch { self.error = error.localizedDescription }
        await refresh()
    }
    func chooseDirectory() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
    func reveal(_ path: String) { NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) }
    func openSettings() {
        if !NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
    }
}
