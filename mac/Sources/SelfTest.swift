import Foundation
import JavaScriptCore

/// Checks run by GitHub on a real Mac: "NetSpeedMonitor --self-test logic | network | settings | hosts".
enum SelfTest {
    private static var failures = 0

    private static func check(_ what: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print((ok ? "ok    " : "FAIL  ") + what + (ok ? "" : "  " + detail()))
        fflush(stdout)
        if !ok { failures += 1 }
    }

    static func run(_ part: String?) -> Never {
        switch part {
        case "logic": logic()
        case "network": network()
        case "settings": macSettings()
        case "hosts": hosts()
        default: check("known test name", false)
        }
        print(failures == 0 ? "All passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    private static func net(_ id: String, ok: Int = 5, fail: Int = 0, ever: Bool = true, index: UInt32 = 4) -> Adapter {
        Adapter(id: id, name: id, kind: "Ethernet", bsd: "en0", index: index, ipv4: "10.0.0.2", hasGateway: true, internetOk: fail == 0, okStreak: ok, failStreak: fail, everOk: ever)
    }

    // ---------------------------------------------------------------- no network needed

    private static func logic() {
        check("speed text", Format.speed(14.2 * 1048576, bits: false) == "14.2 MB/s" && Format.speed(125_000, bits: true) == "1.0 Mbps" && Format.speed(-1, bits: false) == "0 B/s")
        check("size text", Format.bytes(1536) == "1.50 KB" && Format.bytes(5) == "5 B")
        check("counter goes up", NetMonitor.delta(150, 100) == 50)
        check("counter wraps at 4 GB", NetMonitor.delta(100, (1 << 32) - 50) == 150)
        check("counter reset is ignored", NetMonitor.delta(10, 5000) == 0 && NetMonitor.delta(10, 1 << 40) == 0)

        check("domain from a link", Domains.normalize(" https://www.Example.com:443/a?b ") == "www.example.com")
        check("bad domains refused", ["", "abc", "a b.com", "-a.com", "x.1", "a..com", "ex\"ample.com"].allSatisfy { Domains.normalize($0) == nil })
        check("website of a host", Domains.site("login.bank.co.in") == "bank.co.in" && Domains.site("www.a.com") == "a.com" && Domains.site("1.2.3.4") == "1.2.3.4")
        check("sub-domain match", Domains.matches("a.b.sbi", ["sbi"]) && !Domains.matches("notsbi.com", ["sbi.com"]))
        check("host and port", CombinedProxy.splitHostPort("[::1]:80", 1) == ("::1", 80) && CombinedProxy.splitHostPort("a.com", 443) == ("a.com", 443))

        // auto-switch
        let a = net("A"), b = net("B")
        func pick(_ l: [Adapter], _ c: String?, _ f: String? = nil) -> String? { AutoSwitcher.choose(l, current: c, forced: f)?.id }
        check("starts with the preferred one", pick([a, b], nil) == "A")
        check("one failed check is not enough", pick([net("A", ok: 0, fail: 1), b], "A") == "A")
        check("moves on after two", pick([net("A", ok: 0, fail: 2), b], "A") == "B")
        check("does not return too early", pick([net("A", ok: 1), b], "B") == "B")
        check("returns when stable", pick([net("A", ok: 2), b], "B") == "A")
        check("the user's choice wins", pick([a, b], "A", "B") == "B")
        check("keeps the current one if nothing works", AutoSwitcher.choose([net("A", ok: 0, fail: 3), net("B", ok: 0, fail: 3)], current: "A", forced: nil) == nil)

        // sharing connections
        let p = CombinedProxy()
        p.setRules(never: ["bank.com"], boost: ["fast.com"])
        p.update([net("A"), net("B")]) { _ in 1 }
        check("never-combine sites are left alone", p.candidates("login.bank.com").isEmpty)
        check("boost sites use both", Set((0..<6).map { _ in p.candidates("x.fast.com")[0].id }) == ["A", "B"])
        let pin = p.candidates("www.shop.com")[0].id
        check("a website stays on one network", (0..<6).allSatisfy { _ in p.candidates("api.shop.com")[0].id == pin })
        check("different websites use both", Set((0..<8).map { p.candidates("site\($0).com")[0].id }) == ["A", "B"])
        p.update([net("A"), net("B")]) { $0 == "A" ? 10 : 1 }
        check("a faster network is preferred", p.candidates("new.fast.com")[0].id == "A")
        p.update([net("A", ok: 0, fail: 3), net("B")]) { _ in 1 }
        check("an offline network is left out", p.candidates("www.shop.com").map(\.id) == ["B"])

        // the proxy file, run by Apple's own JavaScript engine
        let js = JSContext()!
        js.evaluateScript("function isPlainHostName(h){return h.indexOf('.')<0} function dnsDomainIs(h,d){return h.length>=d.length&&h.slice(-d.length)==d}")
        js.evaluateScript(p.pac)
        func route(_ h: String) -> String { js.evaluateScript("FindProxyForURL('http://\(h)/','\(h)')")?.toString() ?? "" }
        check("proxy file: websites", route("www.example.com") == "PROXY 127.0.0.1:0; DIRECT", route("www.example.com"))
        check("proxy file: direct", ["login.bank.com", "bank.com", "printer", "nas.local", "192.168.1.1", "172.20.0.1", "10.1.1.1", "127.0.0.1", "::1"].allSatisfy { route($0) == "DIRECT" })
        check("proxy file: not direct", ["172.32.0.1", "10.example.com", "mybank.com"].allSatisfy { route($0).hasPrefix("PROXY") })

        // bonding format
        check("bonding piece", BondClient.frame(4, 1, 258, Data([9])) == Data([4, 0, 0, 0, 1, 0, 0, 1, 2, 0, 0, 0, 1, 9]))
        let s = BondStream(BondClient(address: "h:1", password: ""), 1)
        s.received(1, Data([2])); s.received(0, Data([1])); s.received(0, Data([7])); s.ended(3); s.received(2, Data([3]))
        check("pieces are put in order", [s.read(), s.read(), s.read(), s.read()] == [Data([1]), Data([2]), Data([3]), nil])

        // hosts file
        let mine = "127.0.0.1 localhost\n# my own line\n10.0.0.5 nas\n", one = AdBlocker.merge(mine, ["ads.com"])
        check("hosts: own lines stay", one.hasPrefix(mine) && one.contains("\n0.0.0.0 ads.com\n:: ads.com\n"))
        check("hosts: replaced, not added twice", AdBlocker.merge(one, ["ads.com"]) == one)
        check("hosts: removed completely", AdBlocker.merge(one, []) == mine)
        check("ad list is read", AdBlocker.parse("# x\n127.0.0.1 localhost\n0.0.0.0 0.0.0.0\n0.0.0.0 Ads.com # c\n0.0.0.0 bad_name\n") == ["ads.com"])
        AdBlocker.custom.save(["mine.com", "www.apple.com"]); AdBlocker.allowed.save(["criteo.com"])
        let d = AdBlocker.domains(fullList: false)
        check("own, allowed and protected domains", d.contains("mine.com") && !d.contains("criteo.com") && !d.contains("www.apple.com") && d.count > 100)

        // saved files
        var set = Settings()
        set.useBits = true; set.originalOrder = ["Wi-Fi"]; set.proxyBackup = ["Wi-Fi": ProxyBackup(url: "http://x", on: true)]
        set.save()
        check("settings are kept", Settings.load() == set)
        try? Data("{\"useBits\":true,\"future\":1}".utf8).write(to: AppInfo.file("settings.json"))
        check("old settings are filled in", Settings.load().useBits && Settings.load().adFullList)
        try? Data("{broken".utf8).write(to: AppInfo.file("settings.json"))
        check("damaged settings start fresh, with a copy", Settings.load() == Settings() && FileManager.default.fileExists(atPath: AppInfo.file("settings-damaged.json").path))
        SpeedHistory.clear()
        SpeedHistory.add([SpeedResult(id: "1", name: "My \"Wi-Fi\", home", kind: "Wi-Fi", ping: 9, jitter: 1, down: 50.5, up: 20)])
        let h = SpeedHistory.load(5).first
        check("history is kept", h?.name == "My \"Wi-Fi\", home" && h?.down == 50.5 && h?.ping == 9)
    }

    // ---------------------------------------------------------------- real internet

    private static func curl(_ args: [String]) -> (code: Int32, out: String) { Shell.run("/usr/bin/curl", ["-sS", "-m", "60"] + args, timeout: 70) }
    private static let big = "https://www.python.org/ftp/python/3.12.0/python-3.12.0-macos11.pkg"

    private static func network() {
        let m = NetMonitor()
        m.sample()
        let sw = AutoSwitcher()
        sw.checkHealth(m)
        let s = m.snapshot
        print("      networks:", s.adapters.map { "\($0.name) [\($0.kind), \($0.bsd), \($0.ipv4 ?? "-")]" }.joined(separator: "; "))
        guard let a = s.adapters.first(where: \.isUp) else { check("a connected network is found", false); return }
        check("the network in use is known", s.activeId == a.id)
        check("it has internet", a.internetOk == true && a.latency >= 0)
        check("DNS servers are found", !m.dnsServers(a.id).isEmpty)

        let lo = if_nametoindex("lo0")
        check("a test really uses the chosen interface", Net.ping("1.1.1.1", interface: a.index, timeout: 3) >= 0 && Net.ping("1.1.1.1", interface: lo, timeout: 2) < 0)

        let t = SpeedTester()
        t.seconds = (4, 4)
        var r = SpeedResult(id: a.id, name: a.name, kind: a.kind, interfaces: [a.index])
        do { try t.run(&r) { _, _, _, _ in } } catch { print("      \(error.localizedDescription)") }
        m.sample()
        print(String(format: "      ping %.0f ms, download %.0f Mbps, upload %.0f Mbps", r.ping, r.down, r.up))
        check("speed test", r.ping > 0 && r.down > 1 && r.up > 1)
        check("live speed counts the test", m.snapshot.sessionDown > 1_000_000 && m.snapshot.sessionUp > 1_000_000, "\(m.snapshot.sessionDown) \(m.snapshot.sessionUp)")
        func secure(_ host: String) -> Bool {
            guard let fd = try? Net.connect(Net.resolve("www.apple.com"), port: 443, interface: 0, timeout: 5).fd else { return false }
            defer { close(fd) }
            Net.setTimeout(fd, 10)
            return (try? TLSSocket(fd: fd, host: host)) != nil
        }
        check("the right certificate is accepted", secure("www.apple.com"))
        check("a wrong certificate is refused", !secure("wrong.example.net"))
        check("DNS speed", Dns.measure("1.1.1.1") > 0 && Dns.measure("192.0.2.1") < 0)

        // combined internet: the same network twice stands in for two networks
        let p = CombinedProxy()
        do { try p.start() } catch { check("the proxy starts", false); return }
        p.setRules(never: ["example.org"], boost: ["python.org"])
        var x = a, y = a
        x.id = "one"; y.id = "two"
        p.update([x, y]) { _ in 1 }
        let via = ["-x", "http://127.0.0.1:\(p.port)"]
        check("https through the proxy", curl(via + ["-o", "/dev/null", "-w", "%{http_code}", "https://www.apple.com"]).out == "200")
        check("http through the proxy", curl(via + ["-L", "-o", "/dev/null", "-w", "%{http_code}", "http://captive.apple.com"]).out == "200")
        check("never-combine sites still open", curl(via + ["-o", "/dev/null", "-w", "%{http_code}", "https://example.org"]).out == "200")
        check("a dead address is reported", curl(via + ["-o", "/dev/null", "-w", "%{http_connect}", "https://no-such-name.invalid"]).out.hasSuffix("502"))
        DispatchQueue.concurrentPerform(iterations: 6) { _ in
            let r = curl(via + ["-o", "/dev/null", "-w", "%{http_code}", big])
            if r.out != "200" { print("      download:", r) }
        }
        for _ in 0..<30 where p.currentLinks.contains(where: { $0.active > 0 }) { usleep(100_000) }      // the last ones are still closing
        p.update([x, y]) { _ in 1 }
        let l = p.currentLinks
        print("      shared:", l.map { Format.bytes($0.bytes) }.joined(separator: " and "))
        check("downloads are shared", l.allSatisfy { $0.bytes > 20_000_000 })
        check("connections are counted down", l.allSatisfy { $0.active == 0 }, l.map { "\($0.active)" }.joined(separator: ","))

        // an exact copy of a file, and a big upload, through a local web server
        let dir = AppInfo.dataDir, file = dir.appendingPathComponent("random.bin")
        let data = Data((0..<20_000_000).map { _ in UInt8.random(in: 0...255) })
        try? data.write(to: file)
        guard let py = argument("--python"), let script = argument("--server") else { check("test tools given", false); return }
        func launch(_ a: [String]) -> Process {
            let q = Process()
            q.executableURL = URL(fileURLWithPath: py)
            q.arguments = a
            do { try q.run() } catch { print("      \(error)") }
            return q
        }
        let web = launch(["-m", "http.server", "47300", "--bind", "127.0.0.1", "-d", dir.path])
        var server = launch([script, "--password", "secret-test-1", "--port", "47301", "--allow-private"])
        defer { web.terminate(); server.terminate() }
        for _ in 0..<40 where Net.ping("127.0.0.1", port: 47300, interface: 0, timeout: 1) < 0 || Net.ping("127.0.0.1", port: 47301, interface: 0, timeout: 1) < 0 { usleep(500_000) }
        print("      local servers:", Net.ping("127.0.0.1", port: 47300, interface: 0, timeout: 1), Net.ping("127.0.0.1", port: 47301, interface: lo, timeout: 1), web.isRunning, server.isRunning)
        func same(_ n: String) -> Bool {
            let to = dir.appendingPathComponent(n)
            let r = curl(via + ["--noproxy", "", "-o", to.path, "http://127.0.0.1:47300/random.bin"])
            if r.code != 0 { print("      \(r)") }
            return (try? Data(contentsOf: to)) == data
        }
        check("files arrive unchanged", same("a.bin"))

        // bonding: two links to the real server script
        func link(_ id: String) -> CombinedProxy.Link { CombinedProxy.Link(id: id, name: id, kind: "Ethernet", index: lo, usable: true) }
        let bad = BondClient(address: "127.0.0.1:47301", password: "wrong-test-1")
        bad.update([link("1")]); sleep(1)
        check("bonding: wrong password is refused", !bad.ready && bad.status.contains("Wrong password"), bad.status)
        bad.stop()
        let b = BondClient(address: "127.0.0.1:47301", password: "secret-test-1")
        for _ in 0..<4 { b.update([link("1"), link("2")]); usleep(500_000) }
        check("bonding: both links connect", b.links == 2, b.status)
        p.bond = b
        let before = p.bonded.bytes
        check("bonding: files arrive unchanged", same("b.bin") && p.bonded.bytes - before >= 20_000_000)
        check("bonding: real website", curl(via + ["-o", "/dev/null", "-w", "%{http_code}", "https://www.apple.com"]).out == "200")
        server.terminate(); server.waitUntilExit(); sleep(1)
        b.update([link("1"), link("2")])
        check("bonding: server gone, sites still open", !b.ready && curl(via + ["-o", "/dev/null", "-w", "%{http_code}", "https://www.apple.com"]).out == "200")
        server = launch([script, "--password", "secret-test-1", "--port", "47301", "--allow-private"])
        sleep(2)
        for _ in 0..<6 { b.update([link("1"), link("2")]); usleep(500_000) }
        check("bonding: connects again by itself", b.links == 2, b.status)
        p.bond = nil
        b.stop()
        p.stop()
        check("the proxy stops", !p.running && curl(via + ["-m", "3", "http://captive.apple.com"]).code != 0)
    }

    // ---------------------------------------------------------------- macOS settings (as a normal admin user, no password)

    private static func macSettings() {
        let m = NetMonitor()
        m.sample()
        guard let a = m.snapshot.adapters.first(where: \.isUp) else { check("a connected network is found", false); return }
        func ok(_ what: String, _ r: (ok: Bool, message: String)) { check(what, r.ok, r.message) }

        // proxy
        ok("an earlier proxy file is set", NetworkSetup.apply([["-setautoproxyurl", a.name, "http://old.invalid/p.pac"], ["-setautoproxystate", a.name, "off"]], reason: nil))
        let before = SystemProxy.current()
        check("it is read", before[a.name] == ProxyBackup(url: "http://old.invalid/p.pac", on: false), "\(before)")
        let p = CombinedProxy()
        try? p.start()
        p.setRules(never: ["example.org"], boost: [])
        p.update([net("one", index: a.index)]) { _ in 1 }
        var backup: [String: ProxyBackup] = [:]
        ok("combined internet switches on", SystemProxy.enable(port: p.port, backup: &backup, reason: nil))
        check("macOS uses it", SystemProxy.active && !SystemProxy.otherProxyInUse())
        sleep(3)
        func get(_ u: String) -> Bool {
            var good = false
            let done = DispatchSemaphore(value: 0)
            URLSession(configuration: .ephemeral).dataTask(with: URL(string: u)!) { _, r, _ in good = (r as? HTTPURLResponse)?.statusCode == 200; done.signal() }.resume()
            _ = done.wait(timeout: .now() + 30)
            return good
        }
        func moved() -> UInt64 { usleep(500_000); return p.currentLinks.map(\.bytes).reduce(0, +) }
        let none = moved()
        check("apps go through it", get("https://www.apple.com") && moved() > none + 5000, "\(moved())")
        check("never-combine sites do not", get("https://example.org") && p.recentHosts.contains("www.apple.com") && !p.recentHosts.contains("example.org"), "\(p.recentHosts)")
        print("      through the app:", p.recentHosts.sorted().joined(separator: ", "))
        p.stop()
        check("the internet still works if the app is gone", get("https://www.apple.com/mac/"))
        var again = backup
        ok("switching on twice", SystemProxy.enable(port: 47120, backup: &again, reason: nil))
        check("keeps the earlier settings", again == backup)
        ok("switches off", SystemProxy.disable(backup))
        check("earlier settings are back", SystemProxy.current()[a.name] == before[a.name] && !SystemProxy.active, "\(SystemProxy.current())")

        // DNS
        ok("DNS changes", Dns.apply("cloudflare", custom: [], services: [a.name], reason: nil))
        sleep(2)
        check("macOS uses it", Dns.identify(m.dnsServers(a.id)) == "cloudflare", "\(m.dnsServers(a.id))")
        ok("DNS goes back", Dns.apply("auto", custom: [], services: [a.name], reason: nil))
        sleep(2)
        check("macOS is back to automatic", Dns.identify(m.dnsServers(a.id)) == "auto" && !Net.resolve("www.apple.com").isEmpty)
        check("wrong custom DNS is refused", !Dns.apply("custom", custom: ["abc", ""], services: [a.name], reason: nil).ok)

        // order of networks
        let order = NetworkSetup.serviceOrder()
        print("      order:", order.joined(separator: ", "))
        if order.count > 1 {
            ok("the last network moves to the top", NetworkSetup.setOrder([order.last!], reason: nil))
            check("macOS agrees", NetworkSetup.serviceOrder().first == order.last)
            ok("the order goes back", NetworkSetup.setOrder(order, reason: nil))
            check("exactly as before", NetworkSetup.serviceOrder() == order)
        }
        check("a refused change is noticed", !NetworkSetup.apply([["-setdnsservers", "No such network", "1.1.1.1"]], reason: nil).ok)
    }

    // ---------------------------------------------------------------- the real hosts file (run as root)

    private static func hosts() {
        let site = "www.google-analytics.com", old = try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)
        do { check("the full list downloads", try AdBlocker.download() > 50_000) } catch { check("the full list downloads", false, error.localizedDescription) }
        let list = AdBlocker.domains(fullList: true)
        let r = AdBlocker.apply(list)
        check("ads are blocked", r.ok, r.message)
        check("every domain is counted", AdBlocker.blockedCount() == list.count, "\(AdBlocker.blockedCount()) of \(list.count)")
        sleep(3)
        func timed(_ h: String) { let t = Date(); _ = Net.resolve(h); print(String(format: "      look-up of %@: %.2f s", h, Date().timeIntervalSince(t))) }
        timed("www.apple.com"); timed("www.apple.com"); timed(site); timed(site); timed("www.wikipedia.org"); timed("www.python.org")
        let a = Net.resolve(site)
        check("an ad site leads nowhere", !a.isEmpty && a.allSatisfy { $0 == "0.0.0.0" || $0 == "::" }, "\(a)")
        check("normal sites still work", !Net.resolve("www.apple.com").isEmpty && !Net.resolve("github.com").contains("0.0.0.0"))
        let off = AdBlocker.apply([])
        check("ads are allowed again", off.ok, off.message)
        check("the file is exactly as before", (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) == old)
        var back: [String] = [], tries = 0
        repeat { sleep(1); back = Net.resolve(site); tries += 1 } while tries < 30 && (back.isEmpty || back.contains("0.0.0.0"))
        check("the ad site is back", !back.isEmpty && !back.contains("0.0.0.0"), "\(back)")
        print("      after \(tries) s")
    }
}
