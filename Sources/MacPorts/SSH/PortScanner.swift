import Foundation

/// Lists listening TCP ports on the remote host (Linux `ss`, or `lsof` on macOS/BSD)
/// plus Docker container names for published ports.
enum PortScanner {
    static let script = """
    if command -v ss >/dev/null 2>&1; then echo "##SS"; ss -tlnpH 2>/dev/null; \
    else echo "##LSOF"; lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null; fi; \
    echo "##DOCKER"; docker ps --format "{{.Names}}|{{.Ports}}" 2>/dev/null; true
    """

    static var remoteCommand: String { "sh -c " + Shell.quote(script) }

    struct Result {
        var ports: [RemotePort]
        var docker: [Int: String]
    }

    static func parse(_ output: String) -> Result {
        enum Mode { case none, ss, lsof, docker }
        var mode = Mode.none
        var byPort: [Int: RemotePort] = [:]
        var docker: [Int: String] = [:]

        for raw in output.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            switch line.trimmed {
            case "##SS": mode = .ss; continue
            case "##LSOF": mode = .lsof; continue
            case "##DOCKER": mode = .docker; continue
            default: break
            }
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var local: String?
            var process: String?
            switch mode {
            case .ss:
                guard f.count >= 4 else { continue }
                local = f[3]
                if let r = line.range(of: #"users:\(\("([^"]+)""#, options: .regularExpression) {
                    process = String(line[r]).replacingOccurrences(of: "users:((\"", with: "")
                        .replacingOccurrences(of: "\"", with: "")
                }
            case .lsof:
                guard f.count >= 9, f[0] != "COMMAND" else { continue }
                local = f[8]
                process = f[0].replacingOccurrences(of: "\\x20", with: " ")
            case .docker:
                let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                for port in hostPorts(in: parts[1]) where docker[port] == nil { docker[port] = parts[0] }
                continue
            case .none:
                continue
            }
            guard let local, let (host, port) = splitHostPort(local), isLoopbackOrAny(host) else { continue }
            let name = process.map(cleanName)
            if var existing = byPort[port] {
                if existing.process == nil { existing.process = name; byPort[port] = existing }
            } else {
                byPort[port] = RemotePort(port: port, bind: host, process: name)
            }
        }
        return Result(ports: byPort.values.sorted { $0.port < $1.port }, docker: docker)
    }

    static func splitHostPort(_ s: String) -> (String, Int)? {
        guard let i = s.lastIndex(of: ":"), let port = Int(s[s.index(after: i)...]) else { return nil }
        var host = String(s[..<i])
        if let pct = host.firstIndex(of: "%") { host = String(host[..<pct]) }
        host = host.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
        return (host, port)
    }

    static func isLoopbackOrAny(_ host: String) -> Bool {
        ["0.0.0.0", "*", "::", "::1", "::ffff:127.0.0.1", "localhost"].contains(host) || host.hasPrefix("127.")
    }

    private static func hostPorts(in ports: String) -> [Int] {
        // e.g. "0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp"
        guard let re = try? NSRegularExpression(pattern: #":(\d+)->"#) else { return [] }
        let ns = ports as NSString
        return re.matches(in: ports, range: NSRange(location: 0, length: ns.length))
            .compactMap { Int(ns.substring(with: $0.range(at: 1))) }
    }

    private static func cleanName(_ s: String) -> String {
        // Linux thread names like "node-MainThread" read better as "node".
        s.hasSuffix("-MainThread") ? String(s.dropLast("-MainThread".count)) : s
    }
}
