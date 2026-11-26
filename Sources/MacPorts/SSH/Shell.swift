import Foundation

struct ShellResult {
    let code: Int32
    let out: String
    let err: String
}

enum Shell {
    static let ssh = "/usr/bin/ssh"

    /// Runs a process off the main thread and returns its output.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 15) async -> ShellResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: ShellResult(code: -1, out: "", err: error.localizedDescription))
                    return
                }
                let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errBox.data = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                killer.cancel()
                cont.resume(returning: ShellResult(
                    code: p.terminationStatus,
                    out: String(decoding: outData, as: UTF8.self),
                    err: String(decoding: errBox.data, as: UTF8.self)))
            }
        }
    }

    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// Thread-safe text accumulator for a long-running process's stderr.
final class LockedText: @unchecked Sendable {
    private let lock = NSLock()
    private var buf = ""
    func append(_ s: String) { lock.lock(); buf += s; if buf.count > 8000 { buf = String(buf.suffix(4000)) }; lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return buf }
    func reset() { lock.lock(); buf = ""; lock.unlock() }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var lastLine: String {
        split(whereSeparator: \.isNewline).map(String.init).last(where: { !$0.trimmed.isEmpty })?.trimmed ?? ""
    }
}
