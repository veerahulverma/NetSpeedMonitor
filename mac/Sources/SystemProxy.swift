import Foundation
import SystemConfiguration

/// Points macOS at the built-in balancer (System Settings > Network > Details > Proxies > Automatic proxy
/// configuration) and puts back exactly what was there before.
enum SystemProxy {
    static func isOurs(_ url: String) -> Bool { url.hasPrefix("http://127.0.0.1:471") && url.contains("/nsm.pac") }

    /// The automatic proxy setting of every network, by network name.
    static func current() -> [String: ProxyBackup] {
        guard let prefs = SCPreferencesCreate(nil, "NetSpeedMonitor" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(prefs), let all = SCNetworkSetCopyServices(set) as NSArray? else { return [:] }
        var out: [String: ProxyBackup] = [:]
        for item in all {
            let s = item as! SCNetworkService
            guard let name = SCNetworkServiceGetName(s) as String?,
                  let p = SCNetworkServiceCopyProtocol(s, kSCNetworkProtocolTypeProxies) else { continue }
            let c = SCNetworkProtocolGetConfiguration(p) as? [String: Any] ?? [:]
            out[name] = ProxyBackup(url: c[kSCPropNetProxiesProxyAutoConfigURLString as String] as? String ?? "",
                                    on: (c[kSCPropNetProxiesProxyAutoConfigEnable as String] as? Int ?? 0) != 0)
        }
        return out
    }

    /// True when another proxy is already set up (company, VPN...): we must not replace it.
    static func otherProxyInUse() -> Bool {
        guard let p = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return false }
        func on(_ k: CFString) -> Bool { (p[k as String] as? Int ?? 0) != 0 }
        if on(kSCPropNetProxiesHTTPEnable) || on(kSCPropNetProxiesHTTPSEnable) || on(kSCPropNetProxiesSOCKSEnable) { return true }
        return on(kSCPropNetProxiesProxyAutoConfigEnable) && !isOurs(p[kSCPropNetProxiesProxyAutoConfigURLString as String] as? String ?? "")
    }

    static var active: Bool { current().values.contains { $0.on && isOurs($0.url) } }

    static func enable(port: Int, backup: inout [String: ProxyBackup], reason: String?) -> (ok: Bool, message: String) {
        let now = current()
        for (name, c) in now where !isOurs(c.url) { backup[name] = c }
        // The number makes macOS read the file again after a change to the site lists.
        let url = "http://127.0.0.1:\(port)/nsm.pac?v=\(Int(Date().timeIntervalSince1970))"
        return NetworkSetup.apply(now.keys.sorted().map { ["-setautoproxyurl", $0, url] }, reason: reason)
    }

    @discardableResult
    static func disable(_ backup: [String: ProxyBackup], reason: String? = nil) -> (ok: Bool, message: String) {
        var commands: [[String]] = []
        for (name, c) in current().sorted(by: { $0.key < $1.key }) where isOurs(c.url) {
            if let b = backup[name], !b.url.isEmpty, !isOurs(b.url) {
                commands.append(["-setautoproxyurl", name, b.url])
                commands.append(["-setautoproxystate", name, b.on ? "on" : "off"])
            } else if c.on { commands.append(["-setautoproxystate", name, "off"]) }
        }
        return NetworkSetup.apply(commands, reason: reason)
    }

    /// Started next to the app while combining is on: waits until the app is gone, then puts the settings back.
    static func watch(_ pid: pid_t) {
        while kill(pid, 0) == 0 { usleep(500_000) }
        usleep(300_000)
        let fresh = Settings.load()
        // A new copy of the app may already be running and using the setting.
        let used = current().values.first { $0.on && isOurs($0.url) }?.url
        if let used, let p = URL(string: used)?.port, let c = try? Net.connect(["127.0.0.1"], port: p, interface: 0, timeout: 1) {
            close(c.fd)
            return
        }
        disable(fresh.proxyBackup)
    }
}
