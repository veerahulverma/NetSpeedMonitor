import Foundation
import CryptoKit

/// Bonding: one link to the user's own server over EACH network. Every website connection is cut into pieces that
/// travel over all links; the server puts them back in order. Same format as server/nsm-bond-server.py.
final class BondClient {
    private enum T { static let open: UInt8 = 1, openOk: UInt8 = 2, openFail: UInt8 = 3, data: UInt8 = 4, fin: UInt8 = 5, rst: UInt8 = 6, ping: UInt8 = 7 }
    private static let magic = Data("NSMB1".utf8), headerSize = 13, highWater = 512 * 1024
    static let chunk = 16384

    private final class Sub {
        let id: String, index: UInt32, fd: Int32
        var alive = true, queue: [Data] = [], pending = 0
        init(_ id: String, _ index: UInt32, _ fd: Int32) { self.id = id; self.index = index; self.fd = fd }
    }

    let host: String, port: Int
    private let password: String
    private let cond = NSCondition()            // guards everything below
    private var subs: [Sub] = []
    private var connecting: Set<String> = []
    private var streams: [UInt32: BondStream] = [:]
    private var session: Data?
    private var nextId: UInt32 = 0
    private var stopped = false, lastPing = Date(), error: String?

    init(address: String, password: String) {
        (host, port) = CombinedProxy.splitHostPort(address.trimmingCharacters(in: .whitespaces), 8443)
        self.password = password
    }

    private func sync<T>(_ f: () throws -> T) rethrows -> T { cond.lock(); defer { cond.unlock() }; return try f() }

    var ready: Bool { sync { !stopped && subs.contains(where: \.alive) } }
    var links: Int { sync { subs.filter(\.alive).count } }
    var status: String {
        sync {
            let n = subs.filter(\.alive).count
            if n > 0 { return "Connected over \(n) network\(n == 1 ? "" : "s")" }
            return error.map { "Not connected: \($0)" } ?? "Connecting to \(host)..."
        }
    }

    func stop() {
        let all: [Sub] = sync { stopped = true; return subs }
        all.forEach(kill)
    }

    /// Called every second with the networks Combined internet can use.
    func update(_ links: [CombinedProxy.Link]) {
        let usable = links.filter(\.usable)
        let gone: [Sub] = sync { subs.filter { s in !s.alive || !usable.contains { $0.id == s.id && $0.index == s.index } } }
        gone.forEach(kill)
        sync {
            guard !stopped else { return }
            for l in usable where !subs.contains(where: { $0.id == l.id }) && !connecting.contains(l.id) {
                // The first link creates the session; the others join it.
                if session == nil && !connecting.isEmpty { break }
                connecting.insert(l.id)
                Net.thread("bond connect") { [weak self] in self?.connect(l) }
            }
            if Date().timeIntervalSince(lastPing) > 15 {
                lastPing = Date()
                for s in subs where s.alive { enqueue(s, BondClient.frame(T.ping, 0, 0, Data())) }
            }
        }
    }

    private func connect(_ link: CombinedProxy.Link) {
        var fd: Int32 = -1
        do {
            let ips = Net.resolve(host).filter(Net.isIPv4)
            if ips.isEmpty { throw AppError("Server address not found") }
            guard let c = try? Net.connect(ips, port: port, interface: link.index, timeout: 8) else { throw AppError("Server not reachable on port \(port)") }
            fd = c.fd
            Net.setOption(fd, SOL_SOCKET, SO_SNDBUF, 256 * 1024)
            Net.setTimeout(fd, 15)
            let hello = try Net.readExactly(fd, 21)
            if hello.prefix(5) != BondClient.magic { throw AppError("Not a NetSpeed bonding server") }
            let old = sync { session }
            let msg = Data([old == nil ? 1 : 2]) + (old ?? Data(count: 16))
            let mac = HMAC<SHA256>.authenticationCode(for: hello.dropFirst(5) + msg, using: SymmetricKey(data: Data(password.utf8)))
            try Net.writeAll(fd, msg + Data(mac))
            let r = try Net.readExactly(fd, 17)
            if r[0] == 1 { throw AppError("Wrong password") }
            if r[0] == 2 { sync { session = nil }; throw AppError("Session expired") }
            Net.setTimeout(fd, 0)
            let s = Sub(link.id, link.index, fd), id = Data(r.dropFirst())
            try sync {
                if stopped || (session != nil && session != id) { throw AppError("Session mismatch") }
                session = id
                subs.append(s)
                connecting.remove(link.id)
                error = nil
            }
            Net.thread("bond write") { [weak self] in self?.writer(s) }
            Net.thread("bond read") { [weak self] in self?.reader(s) }
        } catch {
            if fd >= 0 { close(fd) }
            sync { self.error = error.localizedDescription; connecting.remove(link.id) }
        }
    }

    private func kill(_ s: Sub) {
        let lost: [BondStream] = sync {
            subs.removeAll { $0 === s }
            guard s.alive else { return [] }
            s.alive = false
            shutdown(s.fd, SHUT_RDWR)
            if !subs.contains(where: \.alive) { session = nil }
            // Pieces on this link are lost: end the open connections (browsers and apps try again).
            let all = Array(streams.values)
            streams = [:]
            cond.broadcast()
            return all
        }
        lost.forEach { $0.reset() }
    }

    private func writer(_ s: Sub) {
        while true {
            let next: Data? = sync {
                while s.alive && s.queue.isEmpty { cond.wait() }
                return s.alive ? s.queue.removeFirst() : nil
            }
            guard let next, (try? Net.writeAll(s.fd, next)) != nil else { break }
            sync { s.pending -= next.count; cond.broadcast() }
        }
        kill(s)
    }

    private func reader(_ s: Sub) {
        func u32(_ d: Data, _ o: Int) -> UInt32 { d[o..<o + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        while let h = try? Net.readExactly(s.fd, BondClient.headerSize) {
            let id = u32(h, 1), seq = u32(h, 5), len = Int(u32(h, 9))
            guard len <= 1 << 20, let payload = try? Net.readExactly(s.fd, len) else { break }
            guard let st = sync({ streams[id] }) else { continue }
            switch h[0] {
            case T.data: st.received(seq, payload)
            case T.fin: st.ended(seq)
            case T.rst: forget(id); st.reset()
            case T.openOk: st.opened(nil)
            case T.openFail: forget(id); st.opened(String(decoding: payload, as: UTF8.self))
            default: break
            }
        }
        kill(s)
        // The writer may still be using the socket number: close it once it has stopped.
        usleep(200_000)
        close(s.fd)
    }

    static func frame(_ type: UInt8, _ id: UInt32, _ seq: UInt32, _ data: Data) -> Data {
        var f = Data([type])
        for v in [id, seq, UInt32(data.count)] { withUnsafeBytes(of: v.bigEndian) { f.append(contentsOf: $0) } }
        return f + data
    }

    private func enqueue(_ s: Sub, _ f: Data) { s.pending += f.count; s.queue.append(f); cond.broadcast() }

    /// Sends a piece over the link with the least waiting data; waits while every link is busy.
    private func send(_ type: UInt8, _ id: UInt32, _ seq: UInt32, _ data: Data) throws {
        let f = BondClient.frame(type, id, seq, data)
        try sync {
            while true {
                guard let best = subs.filter(\.alive).min(by: { $0.pending < $1.pending }) else { throw AppError("Bonding server not connected") }
                if best.pending < BondClient.highWater { return enqueue(best, f) }
                cond.wait()
            }
        }
    }

    func open(_ host: String, _ port: Int) throws -> BondStream {
        let st: BondStream = sync { nextId += 1; let s = BondStream(self, nextId); streams[nextId] = s; return s }
        do {
            try send(T.open, st.id, 0, Data("\(host):\(port)".utf8))
            try st.waitOpen(20)
        } catch { forget(st.id); throw error }
        return st
    }

    fileprivate func sendData(_ id: UInt32, _ seq: UInt32, _ d: Data) throws { try send(T.data, id, seq, d) }
    fileprivate func sendEnd(_ id: UInt32, _ seq: UInt32) { try? send(T.fin, id, seq, Data()) }
    fileprivate func sendReset(_ id: UInt32) { try? send(T.rst, id, 0, Data()); forget(id) }
    fileprivate func forget(_ id: UInt32) { sync { _ = streams.removeValue(forKey: id) } }
}

/// One website connection carried over all bonding links and delivered in order.
final class BondStream {
    let id: UInt32
    private let client: BondClient
    private let cond = NSCondition()
    private var early: [UInt32: Data] = [:], ready: [Data] = []
    private var nextIn: UInt32 = 0, nextOut: UInt32 = 0
    private var last: UInt32?, finished = false, broken = false
    private var answer: String??

    init(_ c: BondClient, _ id: UInt32) { client = c; self.id = id }

    private func sync<T>(_ f: () throws -> T) rethrows -> T {
        cond.lock()
        defer { cond.broadcast(); cond.unlock() }
        return try f()
    }

    func received(_ seq: UInt32, _ d: Data) {
        sync {
            if finished || seq < nextIn { return }
            early[seq] = d
            while let p = early.removeValue(forKey: nextIn) { ready.append(p); nextIn += 1 }
            if let last, nextIn >= last { finished = true }
        }
    }

    func ended(_ count: UInt32) { sync { last = count; if nextIn >= count { finished = true } } }
    func reset() { sync { broken = true; finished = true; if answer == nil { answer = .some("Connection reset") } } }
    func opened(_ error: String?) { sync { if answer == nil { answer = .some(error) } } }
    var wasReset: Bool { sync { broken } }

    func waitOpen(_ seconds: Double) throws {
        cond.lock(); defer { cond.unlock() }
        let end = Date().addingTimeInterval(seconds)
        while answer == nil { if !cond.wait(until: end) { throw AppError("Bonding server did not answer") } }
        if let a = answer, let message = a { throw AppError(message) }
    }

    /// The next piece, or nil when the website is finished.
    func read() -> Data? {
        cond.lock(); defer { cond.unlock() }
        while ready.isEmpty && !finished { cond.wait() }
        return ready.isEmpty ? nil : ready.removeFirst()
    }

    func write(_ d: Data) throws {
        var i = d.startIndex
        while i < d.endIndex {
            let e = min(i + BondClient.chunk, d.endIndex)
            let seq: UInt32 = try sync { if broken { throw AppError("Connection reset") }; nextOut += 1; return nextOut - 1 }
            try client.sendData(id, seq, Data(d[i..<e]))
            i = e
        }
    }

    func finish() { client.sendEnd(id, sync { nextOut }) }
    func abort() { client.sendReset(id); reset() }
    func close() { client.forget(id) }
}
