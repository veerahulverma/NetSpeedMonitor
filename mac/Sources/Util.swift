import Foundation

enum AppInfo {
    static let name = "NetSpeed Monitor"
    static let gitHubUser = "veerahulverma"
    static let repoUrl = "https://github.com/veerahulverma/NetSpeedMonitor"
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// Settings, lists and history. NSM_DATA is only used by the tests.
    static let dataDir: URL = {
        let dir: URL
        if let d = ProcessInfo.processInfo.environment["NSM_DATA"] { dir = URL(fileURLWithPath: d) }
        else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("NetSpeedMonitor")
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func file(_ name: String) -> URL { dataDir.appendingPathComponent(name) }
}

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

enum Shell {
    /// Runs a program without a window. Returns its exit code (-1 if it could not run) and everything it printed.
    @discardableResult
    static func run(_ path: String, _ args: [String], timeout: Double = 15) -> (code: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Runs a script as root. macOS shows its own password window; the app never sees the password.
    static func runAsRoot(_ script: String, reason: String) -> (ok: Bool, message: String) {
        if geteuid() == 0 {
            let r = run("/bin/sh", ["-c", script], timeout: 60)
            return (r.code == 0, r.out)
        }
        func lit(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let r = run("/usr/bin/osascript",
                    ["-e", "do shell script \(lit(script)) with prompt \(lit(reason)) with administrator privileges"], timeout: 180)
        if r.code == 0 { return (true, r.out) }
        return (false, r.out.contains("-128") ? "Cancelled" : r.out.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

enum Format {
    static func speed(_ bytesPerSec: Double, bits: Bool) -> String {
        let units = bits ? ["bps", "Kbps", "Mbps", "Gbps"] : ["B/s", "KB/s", "MB/s", "GB/s"]
        var v = max(0, bytesPerSec) * (bits ? 8 : 1)
        var i = 0
        while v >= 1000 && i < 3 { v /= bits ? 1000 : 1024; i += 1 }
        return String(format: i == 0 || v >= 100 ? "%.0f" : "%.1f", v) + " " + units[i]
    }

    static func bytes(_ n: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(n)
        var i = 0
        while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
        return String(format: i == 0 || v >= 100 ? "%.0f" : v < 10 ? "%.2f" : "%.1f", v) + " " + units[i]
    }

    static func mbps(_ v: Double) -> String { v < 0 ? "-" : String(format: v >= 100 ? "%.0f" : "%.1f", v) + " Mbps" }
    static func ms(_ v: Double) -> String { v < 0 ? "-" : String(format: "%.0f ms", v) }
}

enum Domains {
    /// Accepts "example.com" or "https://www.example.com/page". Returns the bare name, or nil if it is not one.
    static func normalize(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let i = s.firstIndex(where: { "/?#:".contains($0) }) { s = String(s[..<i]) }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return isValid(s) ? s : nil
    }

    static func isValid(_ s: String) -> Bool {
        guard s.utf8.count <= 253 else { return false }
        let labels = s.utf8.split(separator: 46, omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for l in labels {
            guard !l.isEmpty, l.count <= 63, l.first != 45, l.last != 45 else { return false }
            guard l.allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }) else { return false }
        }
        let last = labels[labels.count - 1]
        return last.count >= 2 && last.allSatisfy { $0 >= 97 && $0 <= 122 }
    }

    /// True if the host is one of these sites, or a sub-domain of one.
    static func matches(_ host: String, _ sites: Set<String>) -> Bool {
        var h = Substring(host.trimmingCharacters(in: CharacterSet(charactersIn: "[].")).lowercased())
        while true {
            if sites.contains(String(h)) { return true }
            guard let dot = h.firstIndex(of: ".") else { return false }
            h = h[h.index(after: dot)...]
        }
    }

    private static let twoPart = Set(Lists.twoPartSuffixes)

    /// The website a host belongs to: login.bank.co.in -> bank.co.in
    static func site(_ host: String) -> String {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[].")).lowercased()
        if Net.isIPv4(h) || h.contains(":") { return h }
        let p = h.split(separator: ".").map(String.init)
        if p.count <= 2 { return h }
        let last2 = p.suffix(2).joined(separator: ".")
        return twoPart.contains(last2) ? p.suffix(3).joined(separator: ".") : last2
    }
}

/// One domain per line, in the app's data folder.
struct DomainFile {
    let name: String
    var defaults: [String] = []

    func load() -> [String] {
        guard let s = try? String(contentsOf: AppInfo.file(name), encoding: .utf8) else { return defaults.sorted() }
        return Set(s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }).sorted()
    }

    func save(_ list: [String]) {
        try? (Set(list).sorted().joined(separator: "\n") + "\n").write(to: AppInfo.file(name), atomically: true, encoding: .utf8)
    }
}
