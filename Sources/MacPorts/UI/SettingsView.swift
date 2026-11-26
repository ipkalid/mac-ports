import SwiftUI

enum SettingsPane: Hashable {
    case general
    case host(String)
}

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var pane: SettingsPane? = .general
    @State private var addingHost = false

    var body: some View {
        NavigationSplitView {
            List(selection: $pane) {
                Label("General", systemImage: "gearshape").tag(SettingsPane.general)
                Section("Hosts") {
                    ForEach(store.hostAliases, id: \.self) { alias in
                        let s = store.session(for: alias)
                        HStack(spacing: 8) {
                            Circle().fill(s.status.isConnected ? Color.green : (s.status.isProblem ? .orange : .gray.opacity(0.5)))
                                .frame(width: 8, height: 8)
                            Text(alias)
                            Spacer()
                            if s.forwardedCount > 0 {
                                Text("\(s.forwardedCount)").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .tag(SettingsPane.host(alias))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) {
                Button { addingHost = true } label: {
                    Label("Add host…", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } detail: {
            switch pane {
            case .host(let alias):
                HostSettingsView(alias: alias, pane: $pane).id(alias)
            default:
                GeneralSettingsView()
            }
        }
        .sheet(isPresented: $addingHost) {
            AddHostSheet { alias in
                store.addManualHost(alias)
                pane = .host(alias.trimmed)
            }
        }
        .onAppear {
            store.reloadSSHConfig()
            if let a = store.selectedAlias { pane = .host(a) }
        }
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Open mac-ports at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do { try LoginItem.set(on); loginError = nil }
                        catch { loginError = error.localizedDescription; launchAtLogin = LoginItem.isEnabled }
                    }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle("Notify me when a new port is forwarded", isOn: $store.notificationsEnabled)
            }
            Section("How it works") {
                Text("mac-ports keeps one SSH connection per host using your `~/.ssh/config`, keys and agent. Every few seconds it lists the host’s listening ports and forwards them to the same port on this Mac, at `localhost:<port>`.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}

// MARK: - Host

struct HostSettingsView: View {
    @Environment(AppStore.self) private var store
    let alias: String
    @Binding var pane: SettingsPane?
    @State private var excludeText = ""
    @State private var includeText = ""
    @State private var newPin = PinnedForward(local: 0, target: "")
    @State private var newPinLocal = ""
    @State private var confirmRemove = false

    var body: some View {
        let session = store.session(for: alias)
        let cfg = store.config(for: alias)
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alias).font(.title2.weight(.bold))
                        Text(cfg.manual ? "Added by hand · \(store.summary(for: alias))"
                                        : "From ~/.ssh/config · \(store.summary(for: alias))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if session.isRunning || session.status.isConnected {
                        Button("Disconnect") { session.disconnect() }
                    } else {
                        Button("Connect") { session.connect(); store.selectedAlias = alias }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            Section {
                Toggle(isOn: store.binding(alias, \.connectOnLaunch)) {
                    Text("Connect when mac-ports starts")
                    Text("Reconnects automatically if the connection drops")
                }
                Toggle(isOn: store.binding(alias, \.autoForward)) {
                    Text("Auto-forward new ports")
                    Text("Every new listener on this host is forwarded to the same local port")
                }
                Toggle(isOn: store.binding(alias, \.ignoreEphemeral)) {
                    Text("Ignore ephemeral ports (32768–60999)")
                    Text("Hides editor, language-server and browser internals")
                }
            }
            Section {
                LabeledContent("Never forward") {
                    TextField("22, 53, 631", text: $excludeText)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit { store.update(alias) { $0.exclude = parsePorts(excludeText) } }
                }
                LabeledContent("Always forward") {
                    TextField("e.g. 55432", text: $includeText)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit { store.update(alias) { $0.include = parsePorts(includeText) } }
                }
                if !cfg.remaps.isEmpty {
                    LabeledContent("Remapped") {
                        HStack {
                            Text(cfg.remaps.sorted { $0.key < $1.key }.map { "\($0.key)→\($0.value)" }.joined(separator: ", "))
                                .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                            Button("Reset") { store.update(alias) { $0.remaps = [:] } }
                        }
                    }
                }
            } header: {
                Text("Port rules")
            } footer: {
                Text("Comma-separated port numbers. Press Return to apply.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(cfg.pinned) { pin in
                    HStack {
                        Toggle("", isOn: Binding(
                            get: { pin.enabled },
                            set: { v in store.update(alias) { c in
                                if let i = c.pinned.firstIndex(where: { $0.id == pin.id }) { c.pinned[i].enabled = v } } }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        Text(verbatim: "\(pin.local)").font(.system(.body, design: .monospaced)).frame(width: 60, alignment: .leading)
                        Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                        Text(pin.target).font(.system(.body, design: .monospaced))
                        Spacer()
                        Text(pin.label).foregroundStyle(.secondary)
                        Button {
                            store.update(alias) { $0.pinned.removeAll { $0.id == pin.id } }
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove pinned forward \(pin.local)")
                    }
                }
                HStack {
                    TextField("Local", text: $newPinLocal).frame(width: 70)
                    TextField("Remote target, e.g. 172.17.0.2:3301", text: $newPin.target)
                    TextField("Label", text: $newPin.label).frame(width: 140)
                    Button("Add") {
                        guard let l = Int(newPinLocal.trimmed), !newPin.target.trimmed.isEmpty else { return }
                        var p = newPin
                        p.local = l
                        p.target = p.target.trimmed
                        if !p.target.contains(":") { p.target = "localhost:\(p.target)" }
                        store.update(alias) { $0.pinned.append(p) }
                        newPin = PinnedForward(local: 0, target: "")
                        newPinLocal = ""
                    }
                    .disabled(Int(newPinLocal.trimmed) == nil || newPin.target.trimmed.isEmpty)
                }
            } header: {
                Text("Pinned forwards")
            } footer: {
                Text("For targets the port scan can’t see, like containers on the Docker bridge.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if cfg.manual {
                Section {
                    Button("Remove \(alias)…", role: .destructive) { confirmRemove = true }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(alias)
        .onAppear {
            excludeText = cfg.exclude.map(String.init).joined(separator: ", ")
            includeText = cfg.include.map(String.init).joined(separator: ", ")
        }
        .confirmationDialog("Remove \(alias)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                store.removeHost(alias)
                pane = .general
            }
        } message: {
            Text("Its forwards stop and its settings are deleted.")
        }
    }

    private func parsePorts(_ s: String) -> [Int] {
        s.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }.filter { (1...65535).contains($0) }
    }
}

// MARK: - Add host

struct AddHostSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    let onAdd: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a host").font(.headline)
            Text("Enter a host alias from ~/.ssh/config, or user@address. mac-ports signs in with your SSH keys, so `ssh <host>` must work without a password.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("user@192.168.1.20", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add", action: add).keyboardShortcut(.defaultAction)
                    .disabled(text.trimmed.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private func add() {
        guard !text.trimmed.isEmpty else { return }
        onAdd(text)
        dismiss()
    }
}
