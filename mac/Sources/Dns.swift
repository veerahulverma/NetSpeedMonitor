import Foundation

struct DnsProvider: Identifiable, Equatable {
    let id, name, detail: String
    var v4: [String] = [], v6: [String] = []
    var addresses: String { v4.isEmpty ? (id == "custom" ? "" : "From your router / internet provider") : v4.joined(separator: "  ·  ") }
}

enum Dns {
    static let providers = [
        DnsProvider(id: "auto", name: "Automatic", detail: "Use the DNS servers from your router or internet provider (macOS default)."),
        DnsProvider(id: "cloudflare", name: "Cloudflare", detail: "Fast and privacy-focused.",
                    v4: ["1.1.1.1", "1.0.0.1"], v6: ["2606:4700:4700::1111", "2606:4700:4700::1001"]),
        DnsProvider(id: "google", name: "Google Public DNS", detail: "Reliable and fast worldwide.",
                    v4: ["8.8.8.8", "8.8.4.4"], v6: ["2001:4860:4860::8888", "2001:4860:4860::8844"]),
        DnsProvider(id: "adguard", name: "AdGuard DNS", detail: "Blocks ads and trackers for every app, no list needed.",
                    v4: ["94.140.14.14", "94.140.15.15"], v6: ["2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff"]),
        DnsProvider(id: "quad9", name: "Quad9", detail: "Blocks known malware and phishing sites.",
                    v4: ["9.9.9.9", "149.112.112.112"], v6: ["2620:fe::fe", "2620:fe::9"]),
        DnsProvider(id: "cffamily", name: "Cloudflare for Families", detail: "Blocks malware and adult content.",
                    v4: ["1.1.1.3", "1.0.0.3"], v6: ["2606:4700:4700::1113", "2606:4700:4700::1003"]),
        DnsProvider(id: "opendns", name: "OpenDNS", detail: "Cisco's public DNS service.",
                    v4: ["208.67.222.222", "208.67.220.220"], v6: ["2620:119:35::35", "2620:119:53::53"]),
        DnsProvider(id: "custom", name: "Custom", detail: "Your own DNS servers.")]

    static func servers(_ choice: String, _ custom: [String]) -> [String] {
        if choice == "custom" { return custom.map { $0.trimmingCharacters(in: .whitespaces) }.filter(Net.isIP) }
        let p = providers.first { $0.id == choice }
        return (p?.v4 ?? []) + (p?.v6 ?? [])
    }

    static func apply(_ choice: String, custom: [String], services: [String], reason: String?) -> (ok: Bool, message: String) {
        let s = servers(choice, custom)
        if s.isEmpty && choice != "auto" { return (false, "Enter at least one valid DNS server address.") }
        let r = NetworkSetup.apply(services.map { ["-setdnsservers", $0] + (s.isEmpty ? ["Empty"] : s) }, reason: reason)
        Shell.run("/usr/bin/dscacheutil", ["-flushcache"])
        return r
    }

    static func identify(_ servers: [String]) -> String { providers.first { p in servers.contains { p.v4.contains($0) } }?.id ?? "auto" }

    static func query(_ name: String, _ id: UInt16) -> [UInt8] {
        var b: [UInt8] = [UInt8(id >> 8), UInt8(id & 255), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        for l in name.split(separator: ".") { b.append(UInt8(l.utf8.count)); b += Array(l.utf8) }
        return b + [0, 0, 1, 0, 1]
    }

    /// Time a DNS server needs to answer, in ms (best of 3), or -1.
    static func measure(_ server: String) -> Double {
        var best = -1.0
        for _ in 0..<3 {
            let fd = socket(Net.isIPv6(server) ? AF_INET6 : AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            Net.setTimeout(fd, 2)
            let q = query("example.com", UInt16.random(in: 1...65535))
            let t = DispatchTime.now().uptimeNanoseconds
            guard Net.withAddress(server, 53, { Darwin.connect(fd, $0, $1) }) == 0, send(fd, q, q.count, 0) == q.count else { continue }
            var r = [UInt8](repeating: 0, count: 1500)
            let n = recv(fd, &r, r.count, 0)
            let ms = max(1, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
            if n >= 12 && r[0] == q[0] && r[1] == q[1] && (best < 0 || ms < best) { best = ms }
        }
        return best
    }
}
