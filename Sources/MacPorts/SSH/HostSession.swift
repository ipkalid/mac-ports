import Foundation
import Observation

/// Owns one SSH ControlMaster connection to a host, polls its listening ports
/// and keeps `ssh -O forward` / `-O cancel` in sync with what is wanted.
@MainActor
@Observable
final class HostSession {
    let alias: String
    private(set) var status: ConnectionStatus = .disconnected
    private(set) var rows: [PortRow] = []
    private(set) var ignoredRows: [PortRow] = []
    private(set) var lastScan: Date?

    var forwardedCount: Int { active.count }

    @ObservationIgnored private let configProvider: () -> HostConfig
    @ObservationIgnored var onNewForward: ((PortRow) -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var master: Process?
    @ObservationIgnored private let masterErr = LockedText()
    @ObservationIgnored private var rescanRequested = false

    // local port -> ssh target ("localhost:5173")
    private var active: [Int: String] = [:]
    private var conflicts: [Int: (holder: String?, error: String?, suggestion: Int?)] = [:]
    private var webPorts: Set<Int> = []
    @ObservationIgnored private var probed: Set<Int> = []
    @ObservationIgnored private var lastVisible: Set<Int>? = nil
    @ObservationIgnored private var lastScanResult: PortScanner.Result?

    init(alias: String, config: @escaping () -> HostConfig) {
        self.alias = alias
        self.configProvider = config
    }

    private var socketPath: String {
        // Unique per app process, so another copy of the app (or a stale run) can never
        // delete or reuse this connection's control socket.
        let safe = alias.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression).prefix(16)
        return AppPaths.supportDir + "/\(safe)-\(getpid()).sock"
    }

    // MARK: - Connection lifecycle

    var isRunning: Bool { task != nil }

    func connect() {
        guard task == nil else { return }
        task = Task { [weak self] in await self?.runLoop() }
    }

    func disconnect() {
        task?.cancel()
        task = nil
        teardown()
        status = .disconnected
    }

    func retryNow() {
        disconnect()
        connect()
    }

    func rescan() { rescanRequested = true }

    /// Re-run the reconcile step right away using the last scan (after a settings change).
    func applyConfigChange() {
        guard status.isConnected, let last = lastScanResult else { rescan(); return }
        Task { await reconcile(last, notify: false) }
    }

    /// Synchronous shutdown used on app quit.
    func shutdownNow() {
        task?.cancel()
        task = nil
        teardown()
    }

    private func runLoop() async {
        var backoff: Double = 2
        while !Task.isCancelled {
            status = .connecting
            let result = await startMaster()
            if Task.isCancelled { return }
            switch result {
            case .ok:
                backoff = 2
                await pollLoop()
                if Task.isCancelled { return }
                let detail = masterErr.text.lastLine
                teardown()
                schedule(message: "Connection to \(alias) lost", detail: detail, after: backoff)
            case .auth(let detail):
                teardown()
                status = .authFailed(detail: detail)
                task = nil
                return
            case .fail(let detail):
                teardown()
                schedule(message: "Can’t reach \(alias)", detail: detail, after: backoff)
            }
            try? await Task.sleep(for: .seconds(backoff))
            backoff = min(backoff * 2, 30)
        }
    }

    private func schedule(message: String, detail: String, after: Double) {
        status = .retrying(message: message, detail: detail, nextAttempt: Date().addingTimeInterval(after))
    }

    private enum StartResult { case ok, auth(String), fail(String) }

    private func startMaster() async -> StartResult {
        try? FileManager.default.removeItem(atPath: socketPath)
        masterErr.reset()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Shell.ssh)
        p.arguments = ["-M", "-N", "-S", socketPath,
                       "-o", "BatchMode=yes",
                       "-o", "ClearAllForwardings=yes",
                       "-o", "ExitOnForwardFailure=no",
                       "-o", "ControlPersist=no",
                       "-o", "ConnectTimeout=10",
                       "-o", "ServerAliveInterval=10",
                       "-o", "ServerAliveCountMax=3",
                       alias]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let sink = masterErr
        err.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { sink.append(String(decoding: d, as: UTF8.self)) }
        }
        do { try p.run() } catch { return .fail(error.localizedDescription) }
        master = p

        for _ in 0..<75 {   // ~15 s
            if Task.isCancelled { return .fail("Cancelled") }
            if !p.isRunning { break }
            if await check() { return .ok }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if p.isRunning { p.terminate(); return .fail("Timed out connecting to \(alias)") }
        try? await Task.sleep(for: .milliseconds(100))
        let text = masterErr.text
        let detail = text.lastLine.isEmpty ? "ssh exited with code \(p.terminationStatus)" : text.lastLine
        if text.contains("Permission denied") || text.contains("Host key verification failed")
            || text.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return .auth(detail)
        }
        return .fail(detail)
    }

    private func check() async -> Bool {
        await Shell.run(Shell.ssh, ["-S", socketPath, "-O", "check", alias], timeout: 5).code == 0
    }

    private func teardown() {
        if let m = master, m.isRunning {
            m.terminate()   // closes every forward with it
        }
        master = nil
        try? FileManager.default.removeItem(atPath: socketPath)
        active = [:]
        conflicts = [:]
        webPorts = []
        probed = []
        lastVisible = nil
        lastScanResult = nil
        rows = []
        ignoredRows = []
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            guard let m = master, m.isRunning else { return }
            // Without its socket, `ssh -S` silently opens a fresh connection and every
            // `-O forward` fails, so treat a missing socket as a lost connection.
            guard FileManager.default.fileExists(atPath: socketPath) else {
                masterErr.append("\nControl socket disappeared; reconnecting")
                return
            }
            let t0 = Date()
            let r = await Shell.run(Shell.ssh, ["-S", socketPath, alias, PortScanner.remoteCommand], timeout: 15)
            if Task.isCancelled { return }
            if r.code == 0 || r.out.contains("##") {
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                let scan = PortScanner.parse(r.out)
                lastScanResult = scan
                await reconcile(scan, notify: lastVisible != nil)
                lastScan = Date()
                status = .connected(latencyMs: ms)
            } else if !(await check()) {
                return
            }
            rescanRequested = false
            for _ in 0..<12 {   // 3 s, wakes early on rescan()
                if Task.isCancelled || rescanRequested { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    // MARK: - Reconcile

    private func forwardSpec(_ local: Int, _ target: String) -> String { "127.0.0.1:\(local):\(target)" }

    private func reconcile(_ scan: PortScanner.Result, notify: Bool) async {
        let cfg = configProvider()
        let visible = scan.ports.filter { cfg.isVisible($0.port) }
        let ignored = scan.ports.filter { !cfg.isVisible($0.port) }

        struct Want { var target: String; var remote: Int? }
        var desired: [Int: Want] = [:]
        for p in visible where cfg.wantsForward(p.port) {
            desired[cfg.remaps[p.port] ?? p.port] = Want(target: "localhost:\(p.port)", remote: p.port)
        }
        for pin in cfg.pinned where pin.enabled {
            desired[pin.local] = Want(target: pin.target, remote: nil)
        }

        // Cancel forwards that are no longer wanted or changed target.
        for (local, target) in active where desired[local]?.target != target {
            _ = await Shell.run(Shell.ssh, ["-S", socketPath, "-O", "cancel", "-L", forwardSpec(local, target), alias], timeout: 5)
            active[local] = nil
            webPorts.remove(local)
            probed.remove(local)
        }
        conflicts = conflicts.filter { desired[$0.key] != nil }

        var newlyForwarded: [Int] = []
        for local in desired.keys.sorted() where active[local] == nil {
            let want = desired[local]!
            if !LocalPorts.isFree(local) {
                if conflicts[local] == nil {
                    let holder = await LocalPorts.holder(of: local)
                    let taken = Set(active.keys).union(desired.keys)
                    conflicts[local] = (holder, nil, LocalPorts.nextFree(after: local, excluding: taken))
                }
                continue
            }
            let r = await Shell.run(Shell.ssh, ["-S", socketPath, "-O", "forward", "-L", forwardSpec(local, want.target), alias], timeout: 5)
            if r.code == 0 {
                active[local] = want.target
                conflicts[local] = nil
                if let remote = want.remote, notify, !(lastVisible?.contains(remote) ?? true) {
                    newlyForwarded.append(local)
                }
            } else if conflicts[local] == nil {
                let taken = Set(active.keys).union(desired.keys)
                conflicts[local] = (nil, r.err.lastLine, LocalPorts.nextFree(after: local, excluding: taken))
            }
        }

        for local in active.keys where !probed.contains(local) {
            probed.insert(local)
            Task { [weak self] in
                if await LocalPorts.speaksHTTP(local) { self?.markWeb(local) }
            }
        }

        lastVisible = Set(visible.map(\.port))
        buildRows(cfg: cfg, visible: visible, ignored: ignored, docker: scan.docker)

        for local in newlyForwarded {
            if let row = rows.first(where: { $0.local == local }) { onNewForward?(row) }
        }
    }

    private func markWeb(_ port: Int) {
        guard active[port] != nil else { return }
        webPorts.insert(port)
        rows = rows.map { var r = $0; if r.local == port { r.isWeb = true }; return r }
    }

    private func buildRows(cfg: HostConfig, visible: [RemotePort], ignored: [RemotePort], docker: [Int: String]) {
        func name(_ p: RemotePort) -> String { docker[p.port] ?? p.process ?? "unknown" }
        func state(local: Int, wanted: Bool) -> RowState {
            if active[local] != nil { return .forwarded }
            if let c = conflicts[local] { return .conflict(holder: c.holder, error: c.error, suggestion: c.suggestion) }
            return .off
        }

        var out: [PortRow] = []
        for p in visible {
            let local = cfg.remaps[p.port] ?? p.port
            let wanted = cfg.wantsForward(p.port)
            var detail = local == p.port ? "localhost:\(local)" : "localhost:\(local) → \(alias):\(p.port)"
            if docker[p.port] != nil { detail = "docker · " + detail }
            let st = state(local: local, wanted: wanted)
            if case .conflict(let holder, let error, _) = st {
                detail = holder.map { "In use on this Mac by \($0)" } ?? error ?? "Local port \(local) is busy"
            }
            out.append(PortRow(id: "r\(p.port)", remotePort: p.port, pinnedID: nil, local: local,
                               target: "localhost:\(p.port)", name: name(p), detail: detail,
                               state: wanted ? st : .off, isWeb: webPorts.contains(local)))
        }
        for pin in cfg.pinned {
            let st = pin.enabled ? state(local: pin.local, wanted: true) : .off
            var detail = "pinned · \(pin.target)"
            if case .conflict(let holder, let error, _) = st {
                detail = holder.map { "In use on this Mac by \($0)" } ?? error ?? "Local port \(pin.local) is busy"
            }
            out.append(PortRow(id: "p\(pin.id)", remotePort: nil, pinnedID: pin.id, local: pin.local,
                               target: pin.target, name: pin.label.isEmpty ? pin.target : pin.label,
                               detail: detail, state: st, isWeb: webPorts.contains(pin.local)))
        }
        rows = out.sorted { $0.local < $1.local }
        ignoredRows = ignored.map {
            PortRow(id: "i\($0.port)", remotePort: $0.port, pinnedID: nil, local: $0.port,
                    target: "localhost:\($0.port)", name: name($0), detail: "localhost:\($0.port)",
                    state: .ignored, isWeb: false)
        }
    }
}
