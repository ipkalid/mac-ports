import Foundation

enum LocalPorts {
    /// True if `ssh -L 127.0.0.1:port` could bind (mirrors ssh's SO_REUSEADDR bind).
    static func isFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return r == 0
    }

    static func nextFree(after port: Int, excluding taken: Set<Int>) -> Int? {
        var p = port + 1
        while p < min(port + 200, 65535) {
            if !taken.contains(p) && isFree(p) { return p }
            p += 1
        }
        return nil
    }

    /// Name of the local process listening on a port, e.g. "OrbStack".
    static func holder(of port: Int) async -> String? {
        let r = await Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fc"], timeout: 5)
        return r.out.split(whereSeparator: \.isNewline)
            .first(where: { $0.hasPrefix("c") })
            .map { String($0.dropFirst()) }
    }

    /// Whether something on the port answers HTTP.
    static func speaksHTTP(_ port: Int) async -> Bool {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)
        req.timeoutInterval = 2.5
        req.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        do {
            let (_, resp) = try await session.data(for: req)
            return resp is HTTPURLResponse
        } catch {
            return false
        }
    }
}
