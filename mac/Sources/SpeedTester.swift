import Foundation

struct SpeedResult: Identifiable, Equatable {
    var id = "", name = "", kind = ""
    var interfaces: [UInt32] = []       // empty = let macOS choose; several = all at the same time
    var ping = -1.0, jitter = -1.0, down = -1.0, up = -1.0
    var status = "Waiting"
    var running = false, done = false, failed = false
}

enum TestPhase: String { case ping = "PING", download = "DOWNLOAD", upload = "UPLOAD" }

/// Speed test against Cloudflare's public test server. Every connection is tied to one interface, so each
/// network is measured on its own.
final class SpeedTester {
    static let host = "speed.cloudflare.com"
    private let lock = NSLock()
    private var cancelled = false
    var seconds = (down: 10.0, up: 9.0)

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }

    struct Cancelled: Error {}
    private func check() throws { if isCancelled { throw Cancelled() } }

    func run(_ r: inout SpeedResult, report: (SpeedResult, TestPhase, Double, Double) -> Void) throws {
        let ips = Net.resolve(SpeedTester.host).filter(Net.isIPv4)
        if ips.isEmpty { throw AppError("Could not find the test server") }
        let links = r.interfaces.isEmpty ? [0] : r.interfaces
        guard let c = try? Net.connect(ips, port: 443, interface: links[0], timeout: 4) else { throw AppError("No internet on this connection") }
        close(c.fd)

        var samples: [Double] = []
        for i in 0..<8 {
            try check()
            let ms = Net.ping(c.ip, interface: links[0], timeout: 3)
            if ms >= 0 { samples.append(ms); r.ping = samples.sorted()[samples.count / 2] }
            report(r, .ping, max(0, ms), Double(i + 1) / 8)
            usleep(80_000)
        }
        if samples.isEmpty { throw AppError("No internet on this connection") }
        r.jitter = samples.count < 2 ? 0 : zip(samples.dropFirst(), samples).map { abs($0 - $1) }.reduce(0, +) / Double(samples.count - 1)

        for phase in [TestPhase.download, .upload] {
            try check()
            let v = try transfer(links, c.ip, phase == .download) { live, f in
                if phase == .download { r.down = live } else { r.up = live }
                report(r, phase, live, f)
            }
            if phase == .download { r.down = v } else { r.up = v }
        }
    }

    // ---------------------------------------------------------------- moving data

    /// Shared by all threads of one transfer.
    private final class Run {
        let lock = NSLock()
        var bytes = 0, errors = 0, stop = false
        var chunk: [UInt32: Int] = [:]          // request size per network, halved when it is rate-limited
        var fds: Set<Int32> = []
        let done = DispatchGroup()

        func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
        func add(_ n: Int) { sync { bytes += n } }
        func size(_ link: UInt32) -> Int { sync { chunk[link] ?? 25_000_000 } }
        func shrink(_ link: UInt32) { sync { chunk[link] = max(1_000_000, (chunk[link] ?? 25_000_000) / 2) } }
        var stopping: Bool { sync { stop } }
    }

    private func transfer(_ links: [UInt32], _ ip: String, _ download: Bool, _ report: (Double, Double) -> Void) throws -> Double {
        let run = Run(), total = download ? seconds.down : seconds.up, warmup = 1.5
        for i in 0..<(download ? 4 : 3) * links.count {
            let link = links[i % links.count]
            run.done.enter()
            Net.thread("speed test") {
                while !run.stopping {
                    do { try SpeedTester.stream(run, link, ip, download) }
                    catch {
                        if run.sync({ run.errors += 1; return run.errors > 60 }) { break }
                        usleep(150_000)
                    }
                }
                run.done.leave()
            }
        }
        defer {
            run.sync { run.stop = true; for fd in run.fds { shutdown(fd, SHUT_RDWR) } }
            _ = run.done.wait(timeout: .now() + 3)
        }

        let start = DispatchTime.now().uptimeNanoseconds
        var log: [(t: Double, b: Int)] = []
        var warm: (t: Double, b: Int)?
        while true {
            usleep(150_000)
            try check()
            let t = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9, b = run.sync { run.bytes }
            log.append((t, b))
            if warm == nil && t >= warmup { warm = (t, b) }
            let from = log.last { t - $0.t >= 1 } ?? log[0]                 // the last second or so
            report(t > from.t ? Double(b - from.b) * 8 / 1e6 / (t - from.t) : 0, min(1, t / total))
            if t > 6 && b == 0 { throw AppError(download ? "Download failed" : "Upload failed") }
            if t >= total {
                if let w = warm, t - w.t >= 0.5 { return Double(b - w.b) * 8 / 1e6 / (t - w.t) }
                return Double(b) * 8 / 1e6 / t
            }
        }
    }

    private static let block: Data = {
        var d = Data(count: 64 * 1024)
        d.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        return d
    }()

    /// Many requests on one connection, so there is no new handshake for each.
    private static func stream(_ run: Run, _ link: UInt32, _ ip: String, _ download: Bool) throws {
        let fd = try Net.connect([ip], port: 443, interface: link, timeout: 5).fd
        defer { run.sync { _ = run.fds.remove(fd) }; close(fd) }
        if run.sync({ run.fds.insert(fd); return run.stop }) { return }
        Net.setTimeout(fd, 10)
        if download { Net.setOption(fd, SOL_SOCKET, SO_RCVBUF, 4 << 20) } else { Net.setOption(fd, SOL_SOCKET, SO_SNDBUF, 256 * 1024) }
        let tls = try TLSSocket(fd: fd, host: host), http = HTTPReader(tls)
        var refused = 0
        while !run.stopping {
            let size = run.size(link)
            let common = "Host: \(host)\r\nUser-Agent: NetSpeedMonitor/\(AppInfo.version)\r\nConnection: keep-alive\r\n"
            if download {
                try tls.write(Data("GET /__down?bytes=\(size) HTTP/1.1\r\n\(common)Accept: */*\r\n\r\n".utf8))
            } else {
                try tls.write(Data("POST /__up HTTP/1.1\r\n\(common)Content-Type: application/octet-stream\r\nContent-Length: \(size)\r\n\r\n".utf8))
                var sent = 0
                do {
                    while sent < size && !run.stopping {
                        let n = min(block.count, size - sent)
                        try tls.write(n == block.count ? block : block.prefix(n))
                        sent += n
                        run.add(n)
                    }
                } catch {
                    if !run.stopping { run.shrink(link) }     // cut short, usually a rate limit
                    throw error
                }
                if sent < size { return }
            }
            let head = try http.head()
            let ok = head.status == 200
            if ok { refused = 0 } else {
                run.shrink(link)
                refused += 1
                if refused > 8 { throw AppError("Server refused: \(head.status)") }
            }
            try http.body(head) { n in if ok && download { run.add(n) }; return !run.stopping }
            if head.close { return }
        }
    }
}

/// Reads HTTP responses from a kept-alive connection.
final class HTTPReader {
    struct Head { var status = 0, length = -1, chunked = false, close = false }
    private let tls: TLSSocket
    private var buf = [UInt8](repeating: 0, count: 64 * 1024)
    private var pos = 0, end = 0

    init(_ t: TLSSocket) { tls = t }

    private func fill() throws {
        pos = 0
        end = 0
        end = try buf.withUnsafeMutableBytes { try tls.read($0.baseAddress!, $0.count) }
    }

    private func line() throws -> String {
        var s: [UInt8] = []
        while true {
            if pos >= end { try fill() }
            let c = buf[pos]
            pos += 1
            if c == 10 { if s.last == 13 { s.removeLast() }; return String(decoding: s, as: UTF8.self) }
            if s.count > 8192 { throw AppError("Bad response") }
            s.append(c)
        }
    }

    func head() throws -> Head {
        var h = Head()
        let first = try line().split(separator: " ")
        guard first.count >= 2, let st = Int(first[1]) else { throw AppError("Bad response") }
        h.status = st
        while true {
            let l = try line()
            if l.isEmpty { return h }
            guard let c = l.firstIndex(of: ":") else { continue }
            let k = l[..<c].lowercased(), v = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces).lowercased()
            if k == "content-length" { h.length = Int(v) ?? -1 }
            else if k == "transfer-encoding" && v.contains("chunked") { h.chunked = true }
            else if k == "connection" && v.contains("close") { h.close = true }
        }
    }

    /// Reads and drops the body. `got` gets the size of each block and returns false to stop.
    func body(_ h: Head, _ got: (Int) -> Bool) throws {
        func skip(_ count: Int) throws -> Bool {
            var n = count
            while n > 0 {
                if pos >= end { try fill() }
                let take = min(n, end - pos)
                pos += take
                n -= take
                if !got(take) { return false }
            }
            return true
        }
        if h.chunked {
            while true {
                let size = Int(try line().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "", radix: 16) ?? 0
                if size == 0 { while try !line().isEmpty {}; return }
                if try !skip(size) { return }
                _ = try line()
            }
        }
        if h.length > 0 { _ = try skip(h.length) }
        else if h.length < 0 { throw AppError("Bad response") }
    }
}

/// Every finished test, saved with date and time in a file that Numbers and Excel can open.
enum SpeedHistory {
    struct Entry: Identifiable, Equatable { let id = UUID(); var time: Date; var name: String; var ping, down, up: Double }
    static let header = "Date,Time,Connection,Type,Ping (ms),Jitter (ms),Download (Mbps),Upload (Mbps)"
    static var url: URL { AppInfo.file("speed-history.csv") }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd,HH:mm:ss"
        return f
    }()

    private static func rows() -> [String] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).dropFirst().map(String.init)
    }

    static func add(_ done: [SpeedResult]) {
        let now = stamp.string(from: Date())
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        func n(_ v: Double) -> String { v < 0 ? "" : String(format: "%.1f", v) }
        let all = rows() + done.map { [now, q($0.name), q($0.kind), n($0.ping), n($0.jitter), n($0.down), n($0.up)].joined(separator: ",") }
        try? (([header] + all.suffix(2000)).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static func clear() { try? FileManager.default.removeItem(at: url) }

    /// Newest first.
    static func load(_ max: Int) -> [Entry] {
        rows().suffix(max).reversed().compactMap { line in
            let f = split(line)
            guard f.count >= 8, let t = stamp.date(from: f[0] + "," + f[1]) else { return nil }
            return Entry(time: t, name: f[2], ping: Double(f[4]) ?? -1, down: Double(f[6]) ?? -1, up: Double(f[7]) ?? -1)
        }
    }

    static func split(_ line: String) -> [String] {
        var out = [""], quoted = false
        let c = Array(line)
        var i = 0
        while i < c.count {
            if quoted {
                if c[i] == "\"" {
                    if i + 1 < c.count && c[i + 1] == "\"" { out[out.count - 1].append("\""); i += 1 } else { quoted = false }
                } else { out[out.count - 1].append(c[i]) }
            } else if c[i] == "\"" { quoted = true }
            else if c[i] == "," { out.append("") }
            else { out[out.count - 1].append(c[i]) }
            i += 1
        }
        return out
    }
}
