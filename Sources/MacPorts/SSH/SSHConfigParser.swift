import Foundation

struct SSHHostEntry: Hashable {
    var alias: String
    var hostName: String?
    var user: String?

    var summary: String {
        let host = hostName ?? alias
        if let user { return "\(user)@\(host)" }
        return host
    }
}

/// Reads concrete Host aliases from ~/.ssh/config (following Include).
enum SSHConfigParser {
    static var sshDir: String { NSHomeDirectory() + "/.ssh" }

    static func load() -> [SSHHostEntry] {
        var out: [SSHHostEntry] = []
        var seen = Set<String>()
        parse(path: sshDir + "/config", depth: 0, into: &out, seen: &seen)
        return out
    }

    private static func parse(path: String, depth: Int, into out: inout [SSHHostEntry], seen: inout Set<String>) {
        guard depth < 5, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        var current: [Int] = []   // indices into `out` for the active Host block
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = String(raw).trimmed
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let hash = line.range(of: " #") { line = String(line[..<hash.lowerBound]) }
            let parts = line.replacingOccurrences(of: "=", with: " ")
                .split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let key = parts.first?.lowercased() else { continue }
            let args = Array(parts.dropFirst())
            switch key {
            case "include":
                for pattern in args {
                    var p = (pattern as NSString).expandingTildeInPath
                    if !p.hasPrefix("/") { p = sshDir + "/" + p }
                    for file in glob(p) { parse(path: file, depth: depth + 1, into: &out, seen: &seen) }
                }
            case "host":
                current = []
                let concrete = args.filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
                // One entry per block, named after its first alias.
                if let alias = concrete.first, !seen.contains(alias) {
                    seen.formUnion(concrete)
                    out.append(SSHHostEntry(alias: alias))
                    current = [out.count - 1]
                }
            case "match":
                current = []
            case "hostname":
                for i in current where out[i].hostName == nil { out[i].hostName = args.first }
            case "user":
                for i in current where out[i].user == nil { out[i].user = args.first }
            default:
                break
            }
        }
    }

    private static func glob(_ pattern: String) -> [String] {
        var g = glob_t()
        defer { globfree(&g) }
        guard Darwin.glob(pattern, 0, nil, &g) == 0 else { return [] }
        return (0..<Int(g.gl_matchc)).compactMap { i in g.gl_pathv[i].map { String(cString: $0) } }
    }
}
