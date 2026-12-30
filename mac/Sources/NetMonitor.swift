import Foundation
import SystemConfiguration

/// One network from System Settings > Network, with its live speed and internet check.
struct Adapter: Identifiable, Equatable {
    var id = ""                 // service ID
    var name = ""               // the name shown in System Settings
    var kind = ""
    var bsd = ""                // en0, en5...
    var index: UInt32 = 0
    var ipv4: String?
    var hasGateway = false
    var down = 0.0, up = 0.0    // bytes per second
    var internetOk: Bool?
    var latency = -1.0
    var okStreak = 0, failStreak = 0
    var everOk = false

    /// Connected, with an address and a way out.
    var isUp: Bool { ipv4 != nil && hasGateway && index != 0 }
}

struct Service { var id, name, kind, bsd: String }

/// Reads the networks and their traffic counters once a second.
final class NetMonitor {
    private let lock = NSLock()
    private var adapters: [Adapter] = []
    private var counters: [UInt32: (rx: UInt64, tx: UInt64)] = [:]
    private var lastTime: UInt64 = 0
    private var services: [Service] = []
    private var listAge = 0
    private let store = SCDynamicStoreCreate(nil, "NetSpeedMonitor" as CFString, nil, nil)

    private(set) var activeId: String?
    private(set) var historyDown = [Double](repeating: 0, count: 60)
    private(set) var historyUp = [Double](repeating: 0, count: 60)
    private(set) var sessionDown: UInt64 = 0, sessionUp: UInt64 = 0

    struct Snapshot {
        var adapters: [Adapter] = []
        var activeId: String?
        var historyDown = [Double](repeating: 0, count: 60), historyUp = [Double](repeating: 0, count: 60)
        var sessionDown: UInt64 = 0, sessionUp: UInt64 = 0
        var down: Double { historyDown.last ?? 0 }
        var up: Double { historyUp.last ?? 0 }
    }

    var snapshot: Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(adapters: adapters, activeId: activeId, historyDown: historyDown, historyUp: historyUp,
                        sessionDown: sessionDown, sessionUp: sessionUp)
    }

    /// Changes the health fields; everything else is overwritten by the next sample.
    func update(_ body: (inout Adapter) -> Void) {
        lock.lock(); defer { lock.unlock() }
        for i in adapters.indices { body(&adapters[i]) }
    }

    // ---------------------------------------------------------------- networks

    static func kind(type: String, name: String) -> String {
        if type == kSCNetworkInterfaceTypeIEEE80211 as String { return "Wi-Fi" }
        let n = name.lowercased()
        if n.contains("bluetooth") { return "Bluetooth" }
        for w in ["iphone", "ipad", "android", "tether", "rndis", "usb ncm", "pixel", "galaxy", "samsung"] where n.contains(w) { return "USB tethering" }
        if type == kSCNetworkInterfaceTypeWWAN as String { return "Mobile broadband" }
        return "Ethernet"
    }

    static func rank(_ kind: String) -> Int {
        ["Ethernet", "USB tethering", "Wi-Fi", "Mobile broadband", "Bluetooth"].firstIndex(of: kind) ?? 5
    }

    /// The real networks of the current location (no VPNs or bridges).
    static func listServices() -> [Service] {
        guard let prefs = SCPreferencesCreate(nil, "NetSpeedMonitor" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(prefs),
              let all = SCNetworkSetCopyServices(set) as NSArray? else { return [] }
        let types = [kSCNetworkInterfaceTypeIEEE80211, kSCNetworkInterfaceTypeEthernet, kSCNetworkInterfaceTypeWWAN].map { $0 as String }
        return all.compactMap { item in
            let s = item as! SCNetworkService
            guard SCNetworkServiceGetEnabled(s), let i = SCNetworkServiceGetInterface(s),
                  let type = SCNetworkInterfaceGetInterfaceType(i) as String?, types.contains(type),
                  let bsd = SCNetworkInterfaceGetBSDName(i) as String?,
                  let id = SCNetworkServiceGetServiceID(s) as String? else { return nil }
            let name = SCNetworkServiceGetName(s) as String? ?? bsd
            return Service(id: id, name: name, kind: kind(type: type, name: name), bsd: bsd)
        }
    }

    private func value(_ key: String) -> [String: Any] {
        guard let store else { return [:] }
        return SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:]
    }

    /// DNS servers in use: a service's own choice, else what the router gave it.
    func dnsServers(_ serviceId: String) -> [String] {
        for p in ["Setup:", "State:"] {
            if let s = value("\(p)/Network/Service/\(serviceId)/DNS")["ServerAddresses"] as? [String], !s.isEmpty { return s }
        }
        return []
    }

    // ---------------------------------------------------------------- traffic

    /// Bytes received and sent by every interface since it came up.
    static func readCounters() -> [UInt32: (rx: UInt64, tx: UInt64)] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return [:] }
        len += 4096
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return [:] }
        var out: [UInt32: (rx: UInt64, tx: UInt64)] = [:]
        buf.withUnsafeBytes { raw in
            var off = 0
            while off + MemoryLayout<if_msghdr>.size <= len {
                let h = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr.self)
                if h.ifm_msglen == 0 { break }
                if Int32(h.ifm_type) == RTM_IFINFO2, off + MemoryLayout<if_msghdr2>.size <= len {
                    let h2 = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                    out[UInt32(h2.ifm_index)] = (h2.ifm_data.ifi_ibytes, h2.ifm_data.ifi_obytes)
                }
                off += Int(h.ifm_msglen)
            }
        }
        return out
    }

    /// Difference of two counter readings. Some macOS versions only give apps the lower 32 bits, which wrap at 4 GB.
    static func delta(_ now: UInt64, _ before: UInt64) -> UInt64 {
        if now >= before { return now - before }
        let limit: UInt64 = 1 << 32
        guard before < limit else { return 0 }
        let d = now + limit - before
        return d < limit / 2 ? d : 0          // a large step back means the counter was reset
    }

    func sample() {
        if listAge % 5 == 0 { services = NetMonitor.listServices() }
        listAge += 1
        let now = DispatchTime.now().uptimeNanoseconds
        let fresh = NetMonitor.readCounters()
        let primary = value("State:/Network/Global/IPv4")["PrimaryService"] as? String

        var next: [Adapter] = []
        for s in services {
            var a = Adapter(id: s.id, name: s.name, kind: s.kind, bsd: s.bsd, index: if_nametoindex(s.bsd))
            let v4 = value("State:/Network/Service/\(s.id)/IPv4")
            a.ipv4 = (v4["Addresses"] as? [String])?.first { !$0.hasPrefix("169.254.") }
            a.hasGateway = v4["Router"] != nil
            next.append(a)
        }

        lock.lock(); defer { lock.unlock() }
        let secs = lastTime == 0 ? 0 : Double(now - lastTime) / 1e9
        var down = 0.0, up = 0.0
        for i in next.indices {
            if let old = adapters.first(where: { $0.id == next[i].id }) {
                next[i].internetOk = old.internetOk; next[i].latency = old.latency; next[i].everOk = old.everOk
                next[i].okStreak = old.okStreak; next[i].failStreak = old.failStreak
            }
            guard secs > 0.05, let c = fresh[next[i].index], let o = counters[next[i].index] else { continue }
            let rx = NetMonitor.delta(c.rx, o.rx), tx = NetMonitor.delta(c.tx, o.tx)
            next[i].down = Double(rx) / secs
            next[i].up = Double(tx) / secs
            down += next[i].down
            up += next[i].up
            sessionDown += rx
            sessionUp += tx
        }
        adapters = next
        counters = fresh
        lastTime = now
        activeId = primary
        historyDown.removeFirst(); historyDown.append(down)
        historyUp.removeFirst(); historyUp.append(up)
    }
}
