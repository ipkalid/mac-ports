import Foundation
import Observation
import SwiftUI

enum AppPaths {
    static var supportDir: String {
        let dir = NSHomeDirectory() + "/Library/Application Support/mac-ports"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }
    static var configFile: String { supportDir + "/config.json" }
}

private struct PersistedState: Codable {
    var hosts: [HostConfig] = []
    var selected: String?
    var notifications: Bool? = true
}

@MainActor
@Observable
final class AppStore {
    static let shared = AppStore()

    private(set) var sshHosts: [SSHHostEntry] = []
    private(set) var configs: [String: HostConfig] = [:]
    private(set) var sessions: [String: HostSession] = [:]
    var selectedAlias: String? { didSet { save() } }
    var notificationsEnabled = true { didSet { save() } }

    private var started = false

    // MARK: - Hosts

    /// ssh-config hosts first, then hosts added by hand.
    var hostAliases: [String] {
        let fromConfig = sshHosts.map(\.alias)
        let manual = configs.values.filter { $0.manual && !fromConfig.contains($0.alias) }.map(\.alias).sorted()
        return fromConfig + manual
    }

    func entry(for alias: String) -> SSHHostEntry? { sshHosts.first { $0.alias == alias } }

    func summary(for alias: String) -> String {
        entry(for: alias)?.summary ?? alias
    }

    func config(for alias: String) -> HostConfig {
        configs[alias] ?? HostConfig(alias: alias)
    }

    func session(for alias: String) -> HostSession {
        if let s = sessions[alias] { return s }
        let s = HostSession(alias: alias) { [weak self] in
            self?.config(for: alias) ?? HostConfig(alias: alias)
        }
        s.onNewForward = { [weak self] row in
            guard let self, self.notificationsEnabled else { return }
            Notifier.post(title: "localhost:\(row.local) is ready",
                          body: "\(row.name) on \(alias) is now forwarded to this Mac.")
        }
        sessions[alias] = s
        return s
    }

    var selectedSession: HostSession? {
        guard let a = selectedAlias else { return nil }
        return session(for: a)
    }

    func addManualHost(_ alias: String) {
        let a = alias.trimmed
        guard !a.isEmpty else { return }
        if configs[a] == nil { configs[a] = HostConfig(alias: a, manual: true) }
        selectedAlias = a
        save()
    }

    func removeHost(_ alias: String) {
        sessions[alias]?.disconnect()
        sessions[alias] = nil
        configs[alias] = nil
        if selectedAlias == alias { selectedAlias = hostAliases.first }
        save()
    }

    func update(_ alias: String, _ change: (inout HostConfig) -> Void) {
        var c = config(for: alias)
        change(&c)
        configs[alias] = c
        save()
        sessions[alias]?.applyConfigChange()
    }

    func binding<T>(_ alias: String, _ kp: WritableKeyPath<HostConfig, T>) -> Binding<T> {
        Binding(get: { self.config(for: alias)[keyPath: kp] },
                set: { v in self.update(alias) { $0[keyPath: kp] = v } })
    }

    // MARK: - Aggregate state for the menu-bar icon

    var totalForwarded: Int { sessions.values.reduce(0) { $0 + $1.forwardedCount } }
    var anyProblem: Bool { sessions.values.contains { $0.status.isProblem } }
    var anyConnected: Bool { sessions.values.contains { $0.status.isConnected } }

    // MARK: - Row actions

    func setForward(_ row: PortRow, on: Bool, alias: String) {
        update(alias) { c in
            if let id = row.pinnedID, let i = c.pinned.firstIndex(where: { $0.id == id }) {
                c.pinned[i].enabled = on
            } else if let remote = row.remotePort {
                if on == c.autoForward { c.overrides[remote] = nil } else { c.overrides[remote] = on }
            }
        }
    }

    func remap(_ row: PortRow, to local: Int, alias: String) {
        update(alias) { c in
            if let id = row.pinnedID, let i = c.pinned.firstIndex(where: { $0.id == id }) {
                c.pinned[i].local = local
            } else if let remote = row.remotePort {
                c.remaps[remote] = local
                if !c.wantsForward(remote) { c.overrides[remote] = true }
            }
        }
    }

    func forwardIgnored(_ row: PortRow, alias: String) {
        guard let remote = row.remotePort else { return }
        update(alias) { c in
            c.exclude.removeAll { $0 == remote }
            if !c.include.contains(remote) { c.include.append(remote) }
            c.overrides[remote] = c.autoForward ? nil : true
        }
    }

    // MARK: - Lifecycle

    /// Kills SSH masters left behind by an earlier run of the app (e.g. after a crash
    /// or SIGKILL) and removes their sockets, so they can't hold local ports.
    static func cleanUpStaleMasters() {
        let dir = AppPaths.supportDir
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-f", "ssh -M -N -S \(dir)/"]
        try? p.run()
        p.waitUntilExit()
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".sock") {
            try? FileManager.default.removeItem(atPath: dir + "/" + f)
        }
    }

    func start() {
        guard !started else { return }
        Self.cleanUpStaleMasters()
        sshHosts = SSHConfigParser.load()
        load()
        started = true
        if selectedAlias == nil || !hostAliases.contains(selectedAlias!) {
            selectedAlias = hostAliases.first(where: { config(for: $0).connectOnLaunch }) ?? hostAliases.first
        }
        for alias in hostAliases where config(for: alias).connectOnLaunch {
            session(for: alias).connect()
        }
    }

    func reloadSSHConfig() { sshHosts = SSHConfigParser.load() }

    func shutdown() {
        for s in sessions.values { s.shutdownNow() }
    }

    private func load() {
        guard let data = FileManager.default.contents(atPath: AppPaths.configFile) else { return }
        guard let state = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            // Keep the unreadable file instead of overwriting it with defaults.
            let backup = AppPaths.configFile + ".unreadable-\(Int(Date().timeIntervalSince1970))"
            try? FileManager.default.moveItem(atPath: AppPaths.configFile, toPath: backup)
            return
        }
        configs = Dictionary(state.hosts.map { ($0.alias, $0) }, uniquingKeysWith: { a, _ in a })
        notificationsEnabled = state.notifications ?? true
        selectedAlias = state.selected
    }

    private func save() {
        guard started else { return }
        let state = PersistedState(hosts: configs.values.sorted { $0.alias < $1.alias },
                                   selected: selectedAlias, notifications: notificationsEnabled)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(state) {
            try? data.write(to: URL(fileURLWithPath: AppPaths.configFile), options: .atomic)
        }
    }
}
