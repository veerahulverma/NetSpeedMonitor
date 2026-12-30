import Foundation

/// "Combined internet": a small load balancer inside the app. Every new connection a browser or app opens is sent
/// over the least busy network that has working internet. macOS is pointed at it with an automatic proxy file that
/// falls back to a direct connection, so the internet keeps working even if this app stops.
final class CombinedProxy {
    struct Link: Identifiable, Equatable {
        var id: String, name: String, kind: String
        var index: UInt32
        var usable: Bool
        var weight = 1.0
        var active: Int                 // open connections right now
        var bytes: UInt64 = 0
        var bps: Double
        fileprivate var lastBytes: UInt64 = 0
        fileprivate var lastOk = Date.distantPast

        init(id: String, name: String = "", kind: String = "", index: UInt32 = 0, usable: Bool = false, active: Int = 0, bps: Double = 0) {
            self.id = id; self.name = name; self.kind = kind; self.index = index
            self.usable = usable; self.active = active; self.bps = bps
        }
    }

    static let ports = 47120..<47160
    private let lock = NSLock()
    private var links: [Link] = []
    private var pins: [String: (link: String, time: Date)] = [:]
    private var dns: [String: (ips: [String], time: Date)] = [:]
    private var open: Set<Int32> = []
    private var listener: Int32 = -1
    private var lastTick = Date()
    private var turn = 0
    private var never: Set<String> = [], boost: Set<String> = []
    private(set) var port = 0
    private var bondedCount = 0, bondedTotal: UInt64 = 0
    private var stickySites = true
    private var bondClient: BondClient?

    private func sync<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    var running: Bool { sync { listener >= 0 } }
    var currentLinks: [Link] { sync { links } }
    var bonded: (active: Int, bytes: UInt64) { sync { (bondedCount, bondedTotal) } }
    var sticky: Bool { get { sync { stickySites } } set { sync { stickySites = newValue } } }
    /// When connected, sites go through the user's own bonding server.
    var bond: BondClient? { get { sync { bondClient } } set { sync { bondClient = newValue } } }

    func setRules(never: [String], boost: [String]) { sync { self.never = Set(never); self.boost = Set(boost); pins = [:] } }

    // ---------------------------------------------------------------- start / stop

    func start() throws {
        if running { return }
        signal(SIGPIPE, SIG_IGN)
        for p in CombinedProxy.ports {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            Net.setOption(fd, SOL_SOCKET, SO_REUSEADDR, 1)
            if Net.withAddress("127.0.0.1", p, { Darwin.bind(fd, $0, $1) }) == 0, listen(fd, 512) == 0 {
                sync { listener = fd; port = p }
                Net.thread("proxy accept") { [weak self] in self?.accept(on: fd) }
                return
            }
            close(fd)
        }
        throw AppError("No free local port for Combined internet")
    }

    func stop() {
        let fd: Int32 = sync {
            let l = listener
            listener = -1
            for f in open { shutdown(f, SHUT_RDWR) }
            return l
        }
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd) }
    }

    private func accept(on fd: Int32) {
        while sync({ listener == fd }) {
            let c = Darwin.accept(fd, nil, nil)
            if c < 0 { if errno != EINTR { usleep(50_000) }; continue }
            Net.setOption(c, SOL_SOCKET, SO_NOSIGPIPE, 1)
            Net.setOption(c, IPPROTO_TCP, TCP_NODELAY, 1)
            if sync({ open.count > 2000 }) { close(c); continue }
            sync { _ = open.insert(c) }
            Net.thread("proxy") { [weak self] in
                self?.handle(c)
                self?.sync { _ = self?.open.remove(c) }
                close(c)
            }
        }
    }

    // ---------------------------------------------------------------- networks

    /// Called every second with the current networks.
    func update(_ adapters: [Adapter], weight: (String) -> Double) {
        let now = Date()
        sync {
            let secs = max(0.2, now.timeIntervalSince(lastTick))
            lastTick = now
            links = adapters.map { a in
                var l = links.first { $0.id == a.id } ?? Link(id: a.id)
                l.name = a.name; l.kind = a.kind; l.index = a.index
                // One slow check must not drop a network, nor while connections over it still work.
                let healthy = a.internetOk == true || (a.everOk && a.failStreak < 3) || now.timeIntervalSince(l.lastOk) < 20
                l.usable = a.isUp && healthy
                l.weight = max(0.1, weight(a.id))
                l.bps = Double(l.bytes - l.lastBytes) / secs
                l.lastBytes = l.bytes
                return l
            }
        }
    }

    /// Networks to try for a site, best first.
    func candidates(_ host: String) -> [Link] {
        let now = Date()
        return sync {
            if Domains.matches(host, never) { return [] }
            let usable = links.filter(\.usable)
            if usable.isEmpty { return [] }
            turn += 1
            var order = usable.enumerated().sorted { a, b in
                let x = Double(a.element.active + 1) / a.element.weight, y = Double(b.element.active + 1) / b.element.weight
                return x != y ? x < y : (a.offset + turn) % usable.count < (b.offset + turn) % usable.count
            }.map(\.element)
            guard stickySites, !Domains.matches(host, boost) else { return order }
            // Keep a whole website (www.bank.com, login.bank.com) on one network for 12 hours.
            let site = Domains.site(host)
            if let p = pins[site], now.timeIntervalSince(p.time) < 12 * 3600, let i = order.firstIndex(where: { $0.id == p.link }) {
                order.insert(order.remove(at: i), at: 0)
            }
            pins[site] = (order[0].id, now)
            if pins.count > 5000 { pins = pins.filter { now.timeIntervalSince($0.value.time) < 3600 } }
            return order
        }
    }

    private func change(_ id: String, _ f: (inout Link) -> Void) {
        sync { if let i = links.firstIndex(where: { $0.id == id }) { f(&links[i]) } }
    }

    /// Hosts that came through the proxy lately (for the tests).
    var recentHosts: Set<String> { sync { Set(dns.keys) } }

    private func resolve(_ host: String) -> [String] {
        if let c = sync({ dns[host] }), Date().timeIntervalSince(c.time) < 120 { return c.ips }
        let ips = Net.resolve(host)
        if !ips.isEmpty { sync { if dns.count > 2000 { dns = [:] }; dns[host] = (ips, Date()) } }
        return ips
    }

    /// Connects over the best network; if that fails, over the next one.
    private func dial(_ host: String, _ port: Int) throws -> (fd: Int32, link: String?) {
        let ips = resolve(host), v4 = ips.filter(Net.isIPv4)
        if !v4.isEmpty {
            for l in candidates(host) {
                change(l.id) { $0.active += 1 }       // reserved at once, so connections opened together spread out
                if let c = try? Net.connect(v4, port: port, interface: l.index, timeout: 6) {
                    change(l.id) { $0.lastOk = Date() }
                    sync { if pins[Domains.site(host)] != nil { pins[Domains.site(host)] = (l.id, Date()) } }
                    return (c.fd, l.id)
                }
                change(l.id) { $0.active -= 1 }
            }
        }
        return (try Net.connect(ips, port: port, interface: 0, timeout: 8).fd, nil)
    }

    // ---------------------------------------------------------------- one connection

    static func splitHostPort(_ s: String, _ standard: Int) -> (String, Int) {
        guard let c = s.lastIndex(of: ":"), !s[c...].contains("]"), let p = Int(s[s.index(after: c)...]) else {
            return (s.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), standard)
        }
        return (String(s[..<c]).trimmingCharacters(in: CharacterSet(charactersIn: "[]")), p)
    }

    private func handle(_ client: Int32) {
        func reply(_ s: String) { try? Net.writeAll(client, Data(s.utf8)) }
        Net.setTimeout(client, 60)
        var head = Data()
        let mark = Data("\r\n\r\n".utf8)
        var end: Range<Data.Index>?
        while end == nil {
            guard head.count < 65536, let d = try? Net.readSome(client, max: 16384), !d.isEmpty else { return }
            head.append(d)
            end = head.range(of: mark)
        }
        let lines = String(decoding: head[..<end!.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let rest = Data(head[end!.upperBound...])
        let first = lines[0].split(separator: " ").map(String.init)
        guard first.count == 3 else { return reply("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n") }

        if first[0] == "GET" && first[1].hasPrefix("/nsm.pac") {
            let pac = self.pac
            return reply("HTTP/1.1 200 OK\r\nContent-Type: application/x-ns-proxy-autoconfig\r\nCache-Control: no-cache\r\n" +
                         "Content-Length: \(pac.utf8.count)\r\nConnection: close\r\n\r\n\(pac)")
        }

        let connect = first[0] == "CONNECT"
        let host: String, port: Int
        var forward = rest
        if connect { (host, port) = CombinedProxy.splitHostPort(first[1], 443) }
        else {
            guard first[1].lowercased().hasPrefix("http://") else {
                return reply("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
            }
            let target = first[1].dropFirst(7)
            let cut = target.firstIndex { $0 == "/" || $0 == "?" } ?? target.endIndex
            (host, port) = CombinedProxy.splitHostPort(String(target[..<cut].split(separator: "@").last ?? ""), 80)
            let path = target[cut...].hasPrefix("/") ? String(target[cut...]) : "/" + target[cut...]
            // One request per connection keeps the routing simple and correct.
            let drop: Set<String> = ["proxy-connection", "connection", "keep-alive", "proxy-authorization"]
            let kept = lines.dropFirst().filter { !$0.isEmpty && !drop.contains(($0.split(separator: ":").first ?? "").lowercased()) }
            forward = Data(([first[0] + " " + path + " " + first[2]] + kept + ["Connection: close", "", ""]).joined(separator: "\r\n").utf8) + rest
        }
        guard !host.isEmpty, (1...65535).contains(port) else { return }

        if let b = bond, b.ready, !sync({ Domains.matches(host, never) }), let s = try? b.open(host, port) {
            if connect { reply("HTTP/1.1 200 Connection Established\r\n\r\n") }
            return relay(client, through: s, forward)
        }

        guard let up = try? dial(host, port) else { return reply("HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\nContent-Length: 0\r\n\r\n") }
        sync { _ = open.insert(up.fd) }
        defer {
            if let l = up.link { change(l) { $0.active -= 1 } }
            sync { _ = open.remove(up.fd) }
            close(up.fd)
        }
        if connect { reply("HTTP/1.1 200 Connection Established\r\n\r\n") }
        relay(client, up.fd, forward, link: up.link)
    }

    /// Passes data both ways until both sides are finished.
    private func relay(_ a: Int32, _ b: Int32, _ first: Data, link: String?) {
        struct Way { let from, to: Int32; var buf: [UInt8]; var pos = 0, len = 0; var ended = false, closed = false }
        let size = 65536
        var ways = [Way(from: a, to: b, buf: [UInt8](first) + [UInt8](repeating: 0, count: max(0, size - first.count)), len: first.count),
                    Way(from: b, to: a, buf: [UInt8](repeating: 0, count: size))]
        Net.setBlocking(a, false)
        Net.setBlocking(b, false)
        var pending: UInt64 = 0, told = Date()
        func tell(_ force: Bool) {
            guard let link, pending > 0, force || Date().timeIntervalSince(told) > 0.25 else { return }
            change(link) { $0.bytes += pending; $0.lastOk = Date() }
            pending = 0
            told = Date()
        }
        defer { tell(true) }
        while !(ways[0].closed && ways[1].closed) {
            var p = [pollfd(fd: a, events: 0, revents: 0), pollfd(fd: b, events: 0, revents: 0)]
            for w in ways where !w.closed {
                let from = w.from == a ? 0 : 1
                if w.len > 0 { p[1 - from].events |= Int16(POLLOUT) } else if !w.ended { p[from].events |= Int16(POLLIN) }
            }
            // A side with nothing to do is left out, otherwise its hang-up would wake us over and over.
            for i in 0..<2 where p[i].events == 0 { p[i].fd = -1 }
            let half = ways[0].closed || ways[1].closed
            let n = poll(&p, 2, link != nil && pending > 0 ? 250 : half ? 60_000 : -1)
            if n < 0 && errno == EINTR { continue }
            if n == 0 && pending > 0 && link != nil { tell(true); continue }      // quiet now: count what came
            if n <= 0 { return }
            for i in 0..<2 where !ways[i].closed {
                let from = ways[i].from == a ? 0 : 1
                if ways[i].len == 0, !ways[i].ended, p[from].revents != 0 {
                    let r = recv(ways[i].from, &ways[i].buf, size, 0)
                    if r > 0 { ways[i].pos = 0; ways[i].len = r; pending += UInt64(r) }
                    else if r == 0 { ways[i].ended = true }
                    else if errno != EAGAIN && errno != EINTR { return }
                }
                if ways[i].len > 0 {
                    let to = ways[i].to, pos = ways[i].pos, len = ways[i].len
                    let r = ways[i].buf.withUnsafeBytes { send(to, $0.baseAddress! + pos, len, 0) }
                    if r > 0 { ways[i].pos += r; ways[i].len -= r }
                    else if r < 0 && errno != EAGAIN && errno != EINTR { return }
                }
                if ways[i].len == 0 && ways[i].ended { shutdown(ways[i].to, SHUT_WR); ways[i].closed = true }
            }
            tell(false)
        }
    }

    /// The same through the bonding server (pieces over all networks).
    private func relay(_ client: Int32, through s: BondStream, _ first: Data) {
        sync { bondedCount += 1 }
        Net.setTimeout(client, 0)
        let finished = DispatchSemaphore(value: 0)
        Net.thread("bond up") {
            do {
                try s.write(first)
                while true {
                    let d = try Net.readSome(client, max: 16384)
                    if d.isEmpty { break }
                    try s.write(d)
                }
                s.finish()
            } catch { s.abort() }
            finished.signal()
        }
        while let d = s.read() {
            guard (try? Net.writeAll(client, d)) != nil else { s.abort(); break }
            sync { bondedTotal += UInt64(d.count) }
        }
        shutdown(client, s.wasReset ? SHUT_RDWR : SHUT_WR)
        if finished.wait(timeout: .now() + 30) == .timedOut { shutdown(client, SHUT_RDWR); finished.wait() }
        s.close()
        sync { bondedCount -= 1 }
    }

    // ---------------------------------------------------------------- the file macOS reads

    var pac: String {
        let (list, port) = sync { (never.sorted(), self.port) }
        return """
        var direct = [\(list.map { "\"\($0)\"" }.joined(separator: ","))];
        function FindProxyForURL(url, host) {
          host = host.toLowerCase();
          for (var i = 0; i < direct.length; i++)
            if (host == direct[i] || dnsDomainIs(host, "." + direct[i])) return "DIRECT";
          if (isPlainHostName(host) || dnsDomainIs(host, ".local") || host.indexOf(":") >= 0 ||
              /^(127|10|192\\.168|169\\.254|172\\.(1[6-9]|2[0-9]|3[01]))\\.[0-9.]+$/.test(host)) return "DIRECT";
          return "PROXY 127.0.0.1:\(port); DIRECT";
        }

        """
    }
}
