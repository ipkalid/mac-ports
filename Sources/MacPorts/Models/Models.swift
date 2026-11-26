import Foundation

/// A forward that is always wanted, for targets the port scan can't see
/// (for example containers on the Docker bridge).
struct PinnedForward: Codable, Hashable, Identifiable {
    var id = UUID()
    var local: Int
    var target: String
    var label: String = ""
    var enabled: Bool = true
}

/// Per-host settings, persisted in config.json.
struct HostConfig: Codable, Identifiable, Equatable {
    var id: String { alias }
    var alias: String
    var manual = false
    var connectOnLaunch = false
    var autoForward = true
    var ignoreEphemeral = true
    var exclude: [Int] = [22, 53, 631]
    var include: [Int] = []
    var pinned: [PinnedForward] = []
    /// Remote port -> explicitly on/off (differs from autoForward).
    var overrides: [Int: Bool] = [:]
    /// Remote port -> local port, when the same local port is taken.
    var remaps: [Int: Int] = [:]

    static let ephemeralRange = 32768...60999

    init(alias: String, manual: Bool = false) {
        self.alias = alias
        self.manual = manual
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        manual = try c.decodeIfPresent(Bool.self, forKey: .manual) ?? false
        connectOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .connectOnLaunch) ?? false
        autoForward = try c.decodeIfPresent(Bool.self, forKey: .autoForward) ?? true
        ignoreEphemeral = try c.decodeIfPresent(Bool.self, forKey: .ignoreEphemeral) ?? true
        exclude = try c.decodeIfPresent([Int].self, forKey: .exclude) ?? [22, 53, 631]
        include = try c.decodeIfPresent([Int].self, forKey: .include) ?? []
        pinned = try c.decodeIfPresent([PinnedForward].self, forKey: .pinned) ?? []
        overrides = try c.decodeIfPresent([Int: Bool].self, forKey: .overrides) ?? [:]
        remaps = try c.decodeIfPresent([Int: Int].self, forKey: .remaps) ?? [:]
    }

    /// Whether a remote port should be listed (true) or hidden under "ignored".
    func isVisible(_ port: Int) -> Bool {
        if include.contains(port) { return true }
        if exclude.contains(port) { return false }
        if ignoreEphemeral && Self.ephemeralRange.contains(port) { return false }
        return true
    }

    func wantsForward(_ port: Int) -> Bool {
        overrides[port] ?? autoForward
    }
}

struct RemotePort: Hashable {
    var port: Int
    var bind: String
    var process: String?
}

enum RowState: Equatable {
    case forwarded
    case off
    case conflict(holder: String?, error: String?, suggestion: Int?)
    case ignored
}

struct PortRow: Identifiable, Equatable {
    var id: String
    var remotePort: Int?          // nil for pinned forwards
    var pinnedID: UUID?
    var local: Int
    var target: String
    var name: String
    var detail: String
    var state: RowState
    var isWeb: Bool

    var url: URL { URL(string: "http://localhost:\(local)/")! }
}

enum ConnectionStatus: Equatable {
    case disconnected
    case connecting
    case connected(latencyMs: Int)
    case retrying(message: String, detail: String, nextAttempt: Date)
    case authFailed(detail: String)

    var isConnected: Bool { if case .connected = self { return true } else { return false } }
    var isProblem: Bool {
        switch self {
        case .retrying, .authFailed: return true
        default: return false
        }
    }
}
