import SwiftUI
import AppKit
import FoldLinkCore

struct ContentView: View {
    @StateObject private var model = MountModel()
    @State private var selection: String? = "new"
    @State private var draft = SavedMount(name: "New Mount")
    private var selectedActive: MountRecord? { model.active.first { "active:" + $0.target == selection } }
    private var isMounted: Bool { model.active.contains { draft.matches($0) } }
    private var selectedSaved: SavedMount? { model.saved.first { $0.id.uuidString == selection } }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Configurations") {
                    Label("New Mount", systemImage: "plus.circle").tag("new")
                    ForEach(model.saved.filter { saved in !model.active.contains { saved.matches($0) } }) { item in
                        Label(item.name, systemImage: "folder").tag(item.id.uuidString)
                    }
                }
                Section("Active Mounts") {
                    if model.active.isEmpty { Text("No active mounts").foregroundStyle(.secondary) }
                    ForEach(model.active) { item in
                        Label(mountName(item), systemImage: "externaldrive.badge.checkmark")
                            .help(item.target).tag("active:" + item.target)
                    }
                }
            }
            .navigationTitle("FoldLink")
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            .safeAreaInset(edge: .bottom) { extensionStatus.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.bar) }
        } detail: {
            if let item = selectedActive { activeDetail(item) }
            else { editor }
        }
        .toolbar {
            ToolbarItem {
                Button { selection = "new"; draft = SavedMount(name: "New Mount") } label: { Label("Add Mount", systemImage: "plus") }
                    .help("Create a mount configuration").disabled(model.busy)
            }
            ToolbarItem {
                Button { Task { await model.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(model.busy)
            }
        }
        .frame(minWidth: 760, minHeight: 500)
        .alert("FoldLink", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onChange(of: selection) { _, value in
            if let item = model.saved.first(where: { $0.id.uuidString == value }) { draft = item }
            else if value == "new" { draft = SavedMount(name: "New Mount") }
        }
        .onChange(of: model.active) { previous, _ in synchronizeSelection(previousActive: previous) }
        .task {
            await model.load()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
                if NSApp.isActive && !model.busy { await model.refresh() }
            }
        }
    }
    private var extensionStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(model.diagnostics?.extensionEnabled == true ? "Extension enabled" : "Setup required", systemImage: model.diagnostics?.extensionEnabled == true ? "checkmark.circle.fill" : "info.circle")
                .font(.caption).foregroundStyle(model.diagnostics?.extensionEnabled == true ? .green : .secondary)
            if model.diagnostics?.extensionEnabled != true {
                Button("Open System Settings", action: model.openSettings).font(.caption)
            }
            if model.saved.contains(where: \.mountAtLogin) {
                Divider()
                Label(model.loginMountStatus == .enabled ? "Mount at login enabled" : "Background mounting needs setup", systemImage: model.loginMountStatus == .enabled ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.caption)
                if model.loginMountStatus != .enabled {
                    Button("Open Login Items", action: model.openLoginSettings).font(.caption)
                    if model.loginMountStatus == .notRegistered || model.loginMountStatus == .notFound {
                        Button("Enable Background Mounting", action: model.enableLoginMounts).font(.caption)
                    }
                }
            }
        }
    }
    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                title(draft.name.isEmpty ? "New Mount" : draft.name, subtitle: "One directory. Another place to use it.")
                if model.diagnostics?.extensionEnabled != true { setupNotice }
                GroupBox {
                    VStack(alignment: .leading, spacing: 18) {
                        TextField("Name", text: $draft.name).textFieldStyle(.roundedBorder)
                        pathPicker("Source directory", path: $draft.source, explanation: "The existing folder containing your files.")
                        Divider()
                        pathPicker("Mount point", path: $draft.target, explanation: "An existing, empty folder where the source will appear.")
                        Toggle("Read only", isOn: $draft.readOnly)
                        Toggle("Mount at login", isOn: $draft.mountAtLogin)
                        Text("Save this configuration to apply. Enabling background mounting may mount it now and at future logins, without opening this app.")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Changes made through a writable mount affect the source files.").font(.caption).foregroundStyle(.secondary)
                    }.padding(12)
                }.disabled(isMounted || model.busy)
                HStack {
                    if isMounted {
                        Label("Mounted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Spacer()
                        Button("Unmount") { Task { await unmount(draft.target) } }.buttonStyle(.borderedProminent)
                    } else {
                        Button("Save Configuration") {
                            model.save(draft)
                            if model.saved.contains(where: { $0.id == draft.id }) { selection = draft.id.uuidString }
                        }.disabled(!model.configurationReadable)
                        Spacer()
                        Button("Mount") {
                            Task {
                                let target = draft.target
                                await model.mount(draft)
                                if let mounted = model.mounted(at: target) { selection = "active:" + mounted.target }
                            }
                        }.buttonStyle(.borderedProminent)
                            .disabled(draft.source.isEmpty || draft.target.isEmpty)
                    }
                    if model.busy { ProgressView().controlSize(.small) }
                }.disabled(model.busy)
                if !draft.source.isEmpty || !draft.target.isEmpty {
                    HStack {
                        Button("Reveal Source") { model.reveal(draft.source) }.disabled(draft.source.isEmpty)
                        Button("Reveal Target") { model.reveal(draft.target) }.disabled(draft.target.isEmpty)
                    }.controlSize(.small)
                }
                if let saved = selectedSaved {
                    Divider()
                    Button("Remove Configuration", role: .destructive) { model.remove(saved); selection = "new" }
                        .disabled(model.busy || !model.configurationReadable)
                    Text("Removing a configuration leaves its active mount running.").font(.caption).foregroundStyle(.secondary)
                }
                Text("Requires macOS 26+. Mounts stay active when this window closes. Only configurations with Mount at login enabled are restored after you log in.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(32).frame(maxWidth: 740, alignment: .leading).frame(maxWidth: .infinity)
        }
    }
    private func title(_ text: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "folder.badge.gearshape").font(.system(size: 30)).foregroundStyle(.tint)
            Text(text).font(.largeTitle.bold())
            Text(subtitle).foregroundStyle(.secondary)
        }
    }
    private func pathPicker(_ title: String, path: Binding<String>, explanation: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            HStack {
                TextField("Choose a directory…", text: path).textFieldStyle(.roundedBorder).accessibilityLabel(title)
                Button("Choose…") { if let chosen = model.chooseDirectory() { path.wrappedValue = chosen } }.accessibilityLabel("Choose \(title)")
            }
            Text(explanation).font(.caption).foregroundStyle(.secondary)
        }
    }
    private var setupNotice: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label("Enable the filesystem extension", systemImage: "info.circle").font(.headline)
                Text("Install FoldLink.app in Applications and enable it under General → Login Items & Extensions → File System Extensions.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Open System Settings", action: model.openSettings)
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func activeDetail(_ item: MountRecord) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            title(mountName(item), subtitle: item.readOnly ? "Read-only access to the source directory." : "Changes here affect the source files.")
            GroupBox {
                VStack(alignment: .leading, spacing: 16) {
                    LabeledContent("Source") { Text(item.source).textSelection(.enabled) }
                    LabeledContent("Target") { Text(item.target).textSelection(.enabled) }
                    LabeledContent("Access", value: item.readOnly ? "Read only" : "Read and write")
                }.padding(12)
            }
            if let saved = model.saved.first(where: { $0.matches(item) }) {
                Toggle("Mount at login", isOn: Binding(get: { saved.mountAtLogin }, set: { model.setMountAtLogin($0, for: saved) }))
                    .disabled(model.busy || !model.configurationReadable)
                Text("Runs in the background without opening this app. macOS may require approval in Login Items.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Reveal Source") { model.reveal(item.source) }
                Button("Reveal Target") { model.reveal(item.target) }
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Unmount") { Task { await unmount(item.target) } }.buttonStyle(.borderedProminent).disabled(model.busy)
            }
            Spacer()
        }.padding(32)
    }
    private func configurationSelection(for mount: MountRecord?) -> String {
        guard let mount else { return "new" }
        return model.saved.first { $0.matches(mount) }?.id.uuidString ?? "new"
    }
    private func mountName(_ item: MountRecord) -> String {
        if let saved = model.saved.first(where: { $0.matches(item) }) { return saved.name }
        if !draft.target.isEmpty, draft.matches(item), !draft.name.isEmpty { return draft.name }
        return URL(fileURLWithPath: item.target).lastPathComponent
    }
    private func unmount(_ target: String) async {
        let mounted = model.mounted(at: target)
        await model.unmount(target)
        if model.mounted(at: target) == nil { selection = configurationSelection(for: mounted) }
    }
    private func synchronizeSelection(previousActive: [MountRecord]) {
        if let saved = selectedSaved, let mounted = model.active.first(where: { saved.matches($0) }) {
            selection = "active:" + mounted.target
        } else if let selected = selection, selected.hasPrefix("active:") {
            let target = String(selected.dropFirst("active:".count))
            if model.mounted(at: target) == nil { selection = configurationSelection(for: previousActive.first { $0.target == target }) }
        }
    }
}
