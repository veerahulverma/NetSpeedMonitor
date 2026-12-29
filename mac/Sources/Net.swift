import Foundation
import Security

/// Plain sockets that can be tied to one network interface.
enum Net {
    static func isIPv4(_ s: String) -> Bool { var a = in_addr(); return inet_pton(AF_INET, s, &a) == 1 }
    static func isIPv6(_ s: String) -> Bool { var a = in6_addr(); return inet_pton(AF_INET6, s, &a) == 1 }
    static func isIP(_ s: String) -> Bool { isIPv4(s) || isIPv6(s) }

    /// Numeric addresses of a host name, IPv4 first.
    static func resolve(_ host: String) -> [String] {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if isIP(h) { return [h] }
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(h, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var v4: [String] = [], v6: [String] = []
        var p = list
        while let a = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let s = String(cString: buf)
                if a.pointee.ai_family == AF_INET { if !v4.contains(s) { v4.append(s) } }
                else if a.pointee.ai_family == AF_INET6, !v6.contains(s) { v6.append(s) }
            }
            p = a.pointee.ai_next
        }
        return v4 + v6
    }

    static func withAddress<T>(_ ip: String, _ port: Int, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var a4 = sockaddr_in()
        if inet_pton(AF_INET, ip, &a4.sin_addr) == 1 {
            a4.sin_family = sa_family_t(AF_INET)
            a4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            a4.sin_port = in_port_t(UInt16(truncatingIfNeeded: port)).bigEndian
            return withUnsafePointer(to: &a4) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        }
        var a6 = sockaddr_in6()
        if inet_pton(AF_INET6, ip, &a6.sin6_addr) == 1 {
            a6.sin6_family = sa_family_t(AF_INET6)
            a6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            a6.sin6_port = in_port_t(UInt16(truncatingIfNeeded: port)).bigEndian
            return withUnsafePointer(to: &a6) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        }
        return nil
    }

    static func setOption(_ fd: Int32, _ level: Int32, _ name: Int32, _ value: Int32) {
        var v = value
        setsockopt(fd, level, name, &v, socklen_t(MemoryLayout<Int32>.size))
    }

    static func setBlocking(_ fd: Int32, _ on: Bool) {
        let f = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, on ? f & ~O_NONBLOCK : f | O_NONBLOCK)
    }

    static func setTimeout(_ fd: Int32, _ seconds: Int) {
        var t = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Makes a socket use only this interface (0 = let macOS choose). IP_BOUND_IF is 25, IPV6_BOUND_IF is 125.
    static func bind(_ fd: Int32, toInterface index: UInt32, v6: Bool) -> Bool {
        guard index != 0 else { return true }
        var i = index
        return setsockopt(fd, v6 ? IPPROTO_IPV6 : IPPROTO_IP, v6 ? 125 : 25, &i, socklen_t(MemoryLayout<UInt32>.size)) == 0
    }

    /// Tries up to four addresses at once and keeps the first that answers. Returns a blocking socket.
    static func connect(_ ips: [String], port: Int, interface index: UInt32, timeout: Double) throws -> (fd: Int32, ip: String) {
        var tries: [(fd: Int32, ip: String)] = []
        var winner: Int32 = -1
        defer { for t in tries where t.fd != winner { close(t.fd) } }

        for ip in ips.prefix(4) {
            let v6 = isIPv6(ip)
            let fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            tries.append((fd, ip))
            setOption(fd, SOL_SOCKET, SO_NOSIGPIPE, 1)
            setOption(fd, IPPROTO_TCP, TCP_NODELAY, 1)
            guard bind(fd, toInterface: index, v6: v6) else { close(fd); tries.removeLast(); continue }
            setBlocking(fd, false)
            let r = withAddress(ip, port) { Darwin.connect(fd, $0, $1) } ?? -1
            if r != 0 && errno != EINPROGRESS { close(fd); tries.removeLast() }
        }

        let end = Date().addingTimeInterval(timeout)
        var open = tries
        while !open.isEmpty {
            let left = end.timeIntervalSinceNow
            if left <= 0 { break }
            var p = open.map { pollfd(fd: $0.fd, events: Int16(POLLOUT), revents: 0) }
            let n = poll(&p, nfds_t(p.count), Int32(left * 1000) + 1)
            if n < 0 && errno != EINTR { break }
            if n <= 0 { continue }
            for q in p where q.revents != 0 {
                var err: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(q.fd, SOL_SOCKET, SO_ERROR, &err, &len)
                if err == 0 && q.revents & Int16(POLLOUT) != 0, let t = open.first(where: { $0.fd == q.fd }) {
                    winner = t.fd
                    setBlocking(t.fd, true)
                    return t
                }
                open.removeAll { $0.fd == q.fd }
            }
        }
        throw AppError(ips.isEmpty ? "Address not found" : "Connection failed")
    }

    /// Time to open a connection, in ms, or -1.
    static func ping(_ ip: String, port: Int = 443, interface index: UInt32, timeout: Double) -> Double {
        let t = DispatchTime.now().uptimeNanoseconds
        guard let c = try? connect([ip], port: port, interface: index, timeout: timeout) else { return -1 }
        close(c.fd)
        return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
    }

    static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var off = 0
            while off < b.count {
                let n = send(fd, b.baseAddress! + off, b.count - off, 0)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { throw AppError("Connection closed") }
                off += n
            }
        }
    }

    static func readSome(_ fd: Int32, max: Int = 65536) throws -> Data {
        var buf = [UInt8](repeating: 0, count: max)
        while true {
            let n = recv(fd, &buf, max, 0)
            if n < 0 && errno == EINTR { continue }
            if n < 0 { throw AppError("Connection closed") }
            return Data(buf[0..<n])
        }
    }

    static func readExactly(_ fd: Int32, _ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var buf = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            let n = buf.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + got, count - got, 0) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { throw AppError("Connection closed by server") }
            got += n
        }
        return Data(buf)
    }

    static func thread(_ name: String, _ body: @escaping () -> Void) {
        let t = Thread(block: body)
        t.name = name
        t.stackSize = 512 * 1024
        t.start()
    }
}

/// A secure connection over an existing socket, so each network can be tested on its own.
/// (Apple's newer APIs do not allow choosing the interface for a socket we opened ourselves.)
final class TLSSocket {
    let fd: Int32
    private let ctx: SSLContext

    init(fd: Int32, host: String) throws {
        guard let c = SSLCreateContext(nil, .clientSide, .streamType) else { throw AppError("Secure connection failed") }
        self.fd = fd
        ctx = c
        SSLSetIOFuncs(c, { conn, data, len in
            let fd = Int32(Int(bitPattern: conn)), want = len.pointee
            var got = 0
            while got < want {
                let n = recv(fd, data + got, want - got, 0)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { len.pointee = got; return n == 0 ? errSSLClosedGraceful : errSSLClosedAbort }
                got += n
            }
            return noErr
        }, { conn, data, len in
            let fd = Int32(Int(bitPattern: conn)), want = len.pointee
            var put = 0
            while put < want {
                let n = send(fd, data + put, want - put, 0)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { len.pointee = put; return errSSLClosedAbort }
                put += n
            }
            return noErr
        })
        SSLSetConnection(c, UnsafeRawPointer(bitPattern: Int(fd)))
        SSLSetPeerDomainName(c, host, host.utf8.count)
        SSLSetProtocolVersionMin(c, .tlsProtocol12)
        let s = SSLHandshake(c)
        guard s == noErr else { throw AppError("Secure connection failed (\(s))") }
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var off = 0
            while off < b.count {
                var n = 0
                let s = SSLWrite(ctx, b.baseAddress! + off, b.count - off, &n)
                if s != noErr { throw AppError("Connection closed") }
                off += n
            }
        }
    }

    /// Fills the buffer with whatever is available (waits for at least one byte).
    func read(_ buf: UnsafeMutableRawPointer, _ max: Int) throws -> Int {
        var ready = 0
        SSLGetBufferedReadSize(ctx, &ready)
        var n = 0
        let s = SSLRead(ctx, buf, ready > 0 ? min(ready, max) : 1, &n)
        if n == 0 { throw AppError("Connection closed (\(s))") }
        return n
    }
}
