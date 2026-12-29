import AppKit
import ServiceManagement
import UserNotifications

/// Everything the windows show, and the timers behind it. Published values change on the main thread only.
final class AppCore: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case dashboard = "Dashboard", speed = "Speed test", connections = "Connections", combined = "Combined internet"
        case ads = "Ad blocker", dns = "DNS", settings = "Settings", about = "About"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .dashboard: return "house"
            case .speed: return "gauge.with.dots.needle.67percent"
            case .connections: return "network"
            case .combined: return "arrow.up.arrow.down"
            case .ads: return "shield"
            case .dns: return "globe"
            case .settings: return "gearshape"
            case .about: return "info.circle"
            }
        }
    }

    struct Log: Identifiable { let id = UUID(); let time: String, text: String }

    @Published var page = Page.dashboard
    @Published var settings: Settings { didSet { if settings != oldValue { settings.save() } } }
    @Published private(set) var net = NetMonitor.Snapshot()
    @Published private(set) var logs: [Log] = []
    @Published private(set) var switchStatus = ""
    @Published private(set) var switchNeedsPermission = false
    @Published private(set) var links: [CombinedProxy.Link] = []
    @Published private(set) var bondStatus = ""
    @Published private(set) var bondActive = 0
    @Published private(set) var busy: Set<String> = []          // "combined", "ads", "list", "dns", "dnstest", "reset"
    @Published var alert: String?
    // speed test
    @Published private(set) var results: [SpeedResult] = []
    @Published private(set) var testing = false
    @Published private(set) var phase = TestPhase.download
    @Published private(set) var value = 0.0
    @Published private(set) var caption = ""
    @Published private(set) var bestId: String?
    @Published private(set) var history: [SpeedHistory.Entry] = []
    // lists
    @Published private(set) var blockedNow = 0
    @Published private(set) var fullCount = 0
    @Published private(set) var fullDate: Date?
    @Published private(set) var adCustom: [String] = []
    @Published private(set) var adAllowed: [String] = []
    @Published private(set) var neverList: [String] = []
    @Published private(set) var boostList: [String] = []
    @Published private(set) var dnsNow: [String] = []
    @Published private(set) var dnsTimes: [String: Double] = [:]
    @Published var bondPassword = ""

    let monitor = NetMonitor()
    let switcher = AutoSwitcher()
    let proxy = CombinedProxy()
    private let sampler = DispatchQueue(label: "sampler"), checker = DispatchQueue(label: "checker")
    private let changes = DispatchQueue(label: "changes")       // one change to macOS settings at a time
    private var timers: [DispatchSourceTimer] = []
    private var bond: BondClient?, bondKey = ""
    private var tester: SpeedTester?
    private var capacity: [String: Double] = [:]                // each network's learned speed, Mbps
    private var target: String?, forced: String?, applied = ""
    private var watcher: Process?
    private var sampleData = false

    static let never = DomainFile(name: "combined-bypass.txt", defaults: Lists.neverCombine)
    static let boost = DomainFile(name: "combined-boost.txt", defaults: Lists.speedBoost)

    init(sampleData: Bool = false) {
        settings = sampleData ? Settings() : Settings.load()
        self.sampleData = sampleData
        reloadLists()
        if sampleData { loadSample() }
    }

    // ---------------------------------------------------------------- start / stop

    func start() {
        bondPassword = settings.bondServer.isEmpty ? "" : BondPassword.load()
        history = SpeedHistory.load(200)
        log("Started")
        let every: [(Double, DispatchQueue, () -> Void)] = [(1, sampler, { [weak self] in self?.tick() }), (5, checker, { [weak self] in self?.check() })]
        for (secs, queue, work) in every {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + (secs == 1 ? 0.1 : 0.6), repeating: secs)
            t.setEventHandler(handler: work)
            t.resume()
            timers.append(t)
        }
        if settings.combinedOn { setCombined(true, starting: true) }
        else if SystemProxy.active {                        // left behind if the Mac lost power, for example
            let b = settings.proxyBackup
            changes.async { SystemProxy.disable(b) }
        }
        if !settings.autoSwitch, settings.originalOrder != nil { restoreOrder(reason: nil) }
    }

    /// Before quitting: macOS gets its normal settings back.
    func shutDown() {
        timers.forEach { $0.cancel() }
        tester?.cancel()
        let s = settings
        var restored = false
        changes.sync {
            if s.combinedOn || SystemProxy.active { SystemProxy.disable(s.proxyBackup) }
            if let o = s.originalOrder { restored = NetworkSetup.setOrder(o, reason: nil).ok }
        }
        if restored { settings.originalOrder = nil }
        bond?.stop()
        proxy.stop()
    }

    func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        logs.insert(Log(time: f.string(from: Date()), text: s), at: 0)
        if logs.count > 200 { logs.removeLast() }
    }

    private func setBusy(_ k: String, _ on: Bool) { if on { busy.insert(k) } else { busy.remove(k) } }

    /// Runs a slow change off the main thread, then `then` on it.
    private func change<T>(_ key: String, _ work: @escaping () -> T, _ then: @escaping (T) -> Void) {
        setBusy(key, true)
        changes.async {
            let r = work()
            DispatchQueue.main.async { self.setBusy(key, false); then(r) }
        }
    }

    // ---------------------------------------------------------------- every second

    private func tick() {
        monitor.sample()
        let snap = monitor.snapshot
        let dns = snap.activeId.map(monitor.dnsServers) ?? []
        DispatchQueue.main.async { [self] in
            net = snap
            if dnsNow != dns { dnsNow = dns }
            learn()
            if settings.priority.count < 100 {
                let missing = ordered.map(\.id).filter { !settings.priority.contains($0) }
                if !missing.isEmpty { settings.priority += missing }
            }
            if proxy.running {
                proxy.update(ordered, weight: weight)
                links = proxy.currentLinks
                if let bond { bond.update(links); bondStatus = bond.status; bondActive = proxy.bonded.active }
            }
        }
    }

    /// Networks in the order the user prefers.
    var ordered: [Adapter] {
        let p = settings.priority
        func key(_ a: Adapter) -> Int { p.firstIndex(of: a.id) ?? 1000 + NetMonitor.rank(a.kind) }
        return net.adapters.filter { $0.isUp || $0.kind != "Bluetooth" }.sorted { (key($0), $0.name) < (key($1), $1.name) }
    }

    var active: Adapter? { net.adapters.first { $0.id == net.activeId } }

    /// A network's speed is learned from real traffic (slowly forgotten) and from speed tests.
    private func learn() {
        for a in net.adapters {
            var c = max((capacity[a.id] ?? 0) * 0.998, a.down * 8 / 1e6)
            if let r = results.first(where: { $0.id == a.id && $0.done && $0.down > 0 }) { c = max(c, r.down * 0.9) }
            capacity[a.id] = c
        }
    }

    private func weight(_ id: String) -> Double {
        let most = capacity.values.max() ?? 0
        return most < 5 ? 1 : max(capacity[id] ?? 0, most / 4)      // nothing learned yet: share equally
    }

    // ---------------------------------------------------------------- auto-switch

    private func check() {
        switcher.checkHealth(monitor)
        DispatchQueue.main.async { self.decide(reason: nil) }
    }

    private func decide(reason password: String?) {
        guard settings.autoSwitch else { switchStatus = "Off - macOS decides which connection to use"; switchNeedsPermission = false; return }
        let health = Dictionary(monitor.snapshot.adapters.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let up = ordered.compactMap { health[$0.id] }.filter(\.isUp)
        if up.isEmpty { switchStatus = "No connection available"; return }
        guard let c = AutoSwitcher.choose(up, current: target, forced: forced), let a = up.first(where: { $0.id == c.id }) else {
            switchStatus = "No connection has internet right now"
            return
        }
        if forced == c.id || !up.contains(where: { $0.id == forced }) { forced = nil }
        let names = [a.name] + up.filter { $0.id != a.id }.map(\.name), key = names.joined(separator: "\n")
        if key == applied { switchStatus = "On - using \(a.name)"; return }
        if switchNeedsPermission && password == nil { return }      // wait for the user, don't keep asking
        applied = key
        let first = settings.originalOrder == nil
        change("switch", { () -> (order: [String], r: (ok: Bool, message: String)) in
            let before = first ? NetworkSetup.serviceOrder() : []
            return (before, NetworkSetup.setOrder(names, reason: password))
        }) { [self] out in
            if first && !out.order.isEmpty { settings.originalOrder = out.order }
            guard settings.autoSwitch else { restoreOrder(reason: nil); return }      // switched off meanwhile
            guard out.r.ok else {
                applied = ""
                switchNeedsPermission = true
                switchStatus = "macOS needs your permission to change the order"
                return
            }
            switchNeedsPermission = false
            switchStatus = "On - using \(a.name)"
            let old = target
            target = a.id
            if old != a.id {
                log("Now using \(a.name)" + (c.reason.map { " - \($0)" } ?? ""))
                if old != nil, let why = c.reason { notify("Switched to \(a.name)", why) }
            }
        }
    }

    func setAutoSwitch(_ on: Bool) {
        settings.autoSwitch = on
        log(on ? "Auto-switch on" : "Auto-switch off")
        target = nil; applied = ""; switchNeedsPermission = false
        if on { allowNotifications(); decide(reason: AppCore.orderReason) }
        else { restoreOrder(reason: AppCore.orderReason); decide(reason: nil) }
    }

    static let orderReason = "NetSpeed Monitor wants to change which network your Mac uses first."
    func allowSwitching() { decide(reason: AppCore.orderReason) }

    private func restoreOrder(reason: String?) {
        guard let o = settings.originalOrder else { return }
        change("switch", { NetworkSetup.setOrder(o, reason: reason) }) { [self] r in
            if r.ok && !settings.autoSwitch { settings.originalOrder = nil; log("macOS chooses the connection again") }
        }
    }

    func move(_ id: String, _ by: Int) {
        let list = ordered.map(\.id)
        guard let i = list.firstIndex(of: id), list.indices.contains(i + by),
              let a = settings.priority.firstIndex(of: id), let b = settings.priority.firstIndex(of: list[i + by]) else { return }
        settings.priority.swapAt(a, b)
        applied = ""
        decide(reason: nil)
    }

    func use(_ id: String) {
        guard let a = net.adapters.first(where: { $0.id == id }) else { return }
        settings.priority = [id] + settings.priority.filter { $0 != id }
        log("Preferred connection: \(a.name)")
        forced = id
        if settings.autoSwitch { applied = ""; decide(reason: AppCore.orderReason) } else { setAutoSwitch(true) }
    }

    // ---------------------------------------------------------------- combined internet

    static let proxyReason = "NetSpeed Monitor wants to change the network settings for Combined internet."

    func setCombined(_ on: Bool, starting: Bool = false) {
        if !on {
            let b = settings.proxyBackup
            change("combined", { SystemProxy.disable(b, reason: AppCore.proxyReason) }) { [self] r in
                if !r.ok { alert = "Combined internet could not be turned off: \(r.message)"; return }
                settings.combinedOn = false
                applyBond()
                proxy.stop()
                links = []
                log("Combined internet off")
            }
            return
        }
        proxy.setRules(never: neverList, boost: boostList)
        proxy.sticky = settings.combinedSticky
        var backup = settings.proxyBackup
        let reason = starting ? nil : AppCore.proxyReason
        change("combined", { [proxy] () -> String? in
            if SystemProxy.otherProxyInUse() {
                return "Your Mac already uses a proxy (for example from your company or a VPN), so Combined internet can't be used."
            }
            do { try proxy.start() } catch { return error.localizedDescription }
            let r = SystemProxy.enable(port: proxy.port, backup: &backup, reason: reason)
            if r.ok { return nil }
            SystemProxy.disable(backup)
            proxy.stop()
            return "Combined internet could not start: \(r.message)"
        }) { [self] problem in
            settings.proxyBackup = backup
            if let problem {
                settings.combinedOn = false
                log("Combined internet is off: \(problem)")
                if !starting { alert = problem }
                return
            }
            settings.combinedOn = true
            log("Combined internet on")
            proxy.update(ordered, weight: weight)
            links = proxy.currentLinks
            startWatcher()
            applyBond()
        }
    }

    /// A second copy of this program that puts the normal settings back if the app crashes.
    private func startWatcher() {
        guard watcher?.isRunning != true, let exe = Bundle.main.executableURL else { return }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--watch", "\(getpid())"]
        try? p.run()
        watcher = p
    }

    func setSticky(_ on: Bool) { settings.combinedSticky = on; proxy.sticky = on }

    func setRules(never: [String]? = nil, boost: [String]? = nil) {
        if let never { AppCore.never.save(never) }
        if let boost { AppCore.boost.save(boost) }
        reloadLists()
        proxy.setRules(never: neverList, boost: boostList)
        guard never != nil, settings.combinedOn, proxy.running else { return }
        var b = settings.proxyBackup
        let port = proxy.port
        change("combined", { SystemProxy.enable(port: port, backup: &b, reason: nil) }) { _ in }
    }

    func setBond(_ on: Bool) {
        if on && (settings.bondServer.trimmingCharacters(in: .whitespaces).isEmpty || bondPassword.isEmpty) {
            alert = "Enter your server address and password first, then click Save & connect."
            return
        }
        settings.bondOn = on
        log(on ? "Bonding server on (\(settings.bondServer))" : "Bonding server off")
        if on && !settings.combinedOn { setCombined(true) } else { applyBond() }
    }

    func saveBond() { BondPassword.save(bondPassword); if settings.bondOn { applyBond() } else { setBond(true) } }

    private func applyBond() {
        let want = settings.bondOn && settings.combinedOn && proxy.running && !settings.bondServer.isEmpty && !bondPassword.isEmpty
        let key = settings.bondServer + "|" + bondPassword
        if let b = bond, !want || bondKey != key { proxy.bond = nil; b.stop(); bond = nil; bondStatus = "" }
        if want && bond == nil {
            let b = BondClient(address: settings.bondServer, password: bondPassword)
            bond = b
            bondKey = key
            b.update(links)
            proxy.bond = b
            bondStatus = b.status
        }
    }

    // ---------------------------------------------------------------- speed test

    private func prepareTest() {
        let up = ordered.filter(\.isUp)
        results = up.map { SpeedResult(id: $0.id, name: $0.name, kind: $0.kind, interfaces: [$0.index]) }
        if results.isEmpty { results = [SpeedResult(id: "default", name: "Default connection", kind: "macOS chooses")] }
        if settings.combinedOn && up.count > 1 {
            results.append(SpeedResult(id: "combined", name: "Combined (all connections)", kind: "Combined", interfaces: up.map(\.index)))
        }
        bestId = nil; value = 0; caption = ""; phase = .ping
    }

    func toggleTest() { if testing { tester?.cancel(); caption = "Stopping..." } else { startTest() } }

    func startTest() {
        guard !testing, !sampleData else { return }
        prepareTest()
        testing = true
        let t = SpeedTester(), items = results
        tester = t
        log("Speed test started (\(items.count) connection\(items.count == 1 ? "" : "s"))")
        Net.thread("speed test runner") { [weak self] in
            for var r in items {
                func show(_ x: SpeedResult) { DispatchQueue.main.async { if let i = self?.results.firstIndex(where: { $0.id == x.id }) { self?.results[i] = x } } }
                if t.isCancelled { r.status = "Stopped"; show(r); continue }
                r.running = true
                r.status = "Testing..."
                show(r)
                DispatchQueue.main.async { self?.caption = r.name; self?.value = 0 }
                do {
                    try t.run(&r) { now, phase, value, _ in
                        DispatchQueue.main.async { self?.phase = phase; self?.value = value }
                        show(now)
                    }
                    r.done = true
                    r.status = "Done"
                } catch is SpeedTester.Cancelled { r.status = "Stopped" }
                catch { r.failed = true; r.status = error.localizedDescription }
                r.running = false
                show(r)
            }
            DispatchQueue.main.async { self?.finishTest() }
        }
    }

    private func finishTest() {
        testing = false
        tester = nil
        let done = results.filter(\.done)
        guard let best = done.max(by: { $0.down < $1.down }) else {
            value = 0
            caption = results.contains(where: \.failed) ? "Test failed" : "Stopped"
            return
        }
        bestId = done.count > 1 ? best.id : nil
        phase = .download
        value = best.down
        caption = done.count > 1 ? "Fastest: \(best.name)" : best.name
        SpeedHistory.add(done)
        history = SpeedHistory.load(200)
        for r in done { log(String(format: "Speed test %@: ↓ %.1f Mbps  ↑ %.1f Mbps  ping %.0f ms", r.name, r.down, r.up, r.ping)) }
    }

    func clearHistory() { SpeedHistory.clear(); history = [] }

    // ---------------------------------------------------------------- ad blocker

    func reloadLists() {
        adCustom = AdBlocker.custom.load()
        adAllowed = AdBlocker.allowed.load()
        neverList = AppCore.never.load()
        boostList = AppCore.boost.load()
        let f = AppInfo.file(AdBlocker.full.name)
        fullDate = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date
        fullCount = fullDate == nil ? 0 : AdBlocker.full.load().count
        blockedNow = sampleData ? 0 : AdBlocker.blockedCount()
    }

    func setAdBlock(_ on: Bool) {
        let full = settings.adFullList
        change("ads", { () -> (ok: Bool, message: String) in
            if on && full && AdBlocker.full.load().isEmpty {
                do { _ = try AdBlocker.download() } catch { return (false, "The full list could not be downloaded: \(error.localizedDescription)") }
            }
            return AdBlocker.apply(on ? AdBlocker.domains(fullList: full) : [])
        }) { [self] r in
            reloadLists()
            if r.ok { settings.adBlock = on; log(on ? "Ad blocker on (\(blockedNow) domains)" : "Ad blocker off") }
            else if r.message != "Cancelled" { alert = r.message }
        }
    }

    func setFullList(_ on: Bool) { settings.adFullList = on; if settings.adBlock { setAdBlock(true) } }

    func updateFullList() {
        change("list", { () -> String? in do { _ = try AdBlocker.download(); return nil } catch { return error.localizedDescription } }) { [self] problem in
            reloadLists()
            if let problem { alert = problem; return }
            log("Ad list updated (\(fullCount) domains)")
            if settings.adBlock && settings.adFullList { setAdBlock(true) }
        }
    }

    func editAds(custom: [String]? = nil, allowed: [String]? = nil) {
        if let custom { AdBlocker.custom.save(custom) }
        if let allowed { AdBlocker.allowed.save(allowed) }
        reloadLists()
        if settings.adBlock { setAdBlock(true) }
    }

    // ---------------------------------------------------------------- DNS

    func setDns(_ choice: String) {
        // Every real network, so one connected later uses it too.
        let names = net.adapters.map(\.name), custom = [settings.dnsCustom1, settings.dnsCustom2]
        change("dns", { Dns.apply(choice, custom: custom, services: names, reason: "NetSpeed Monitor wants to change your DNS servers.") }) { [self] r in
            if r.ok { settings.dnsChoice = choice; log("DNS: \(Dns.providers.first { $0.id == choice }?.name ?? choice)") }
            else if r.message != "Cancelled" { alert = r.message }
        }
    }

    func testDns() {
        guard !busy.contains("dnstest") else { return }
        setBusy("dnstest", true)
        dnsTimes = [:]
        let auto = dnsNow.first, custom = settings.dnsCustom1
        DispatchQueue.global().async {
            DispatchQueue.concurrentPerform(iterations: Dns.providers.count) { i in
                let p = Dns.providers[i]
                guard let s = p.v4.first ?? (p.id == "auto" ? auto : Net.isIP(custom) ? custom : nil) else { return }
                let ms = Dns.measure(s)
                DispatchQueue.main.async { self.dnsTimes[p.id] = ms }
            }
            DispatchQueue.main.async { self.setBusy("dnstest", false) }
        }
    }

    // ---------------------------------------------------------------- app

    var startsAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { alert = "macOS did not allow this: \(error.localizedDescription) Move the app to the Applications folder first." }
            objectWillChange.send()
        }
    }

    /// Undoes every change to macOS, for before the app is deleted.
    func resetMac() {
        let s = settings, names = net.adapters.map(\.name)
        change("reset", { () -> [String] in
            var problems: [String] = []
            func add(_ r: (ok: Bool, message: String)) { if !r.ok { problems.append(r.message) } }
            add(SystemProxy.disable(s.proxyBackup, reason: AppCore.proxyReason))
            if let o = s.originalOrder { add(NetworkSetup.setOrder(o, reason: AppCore.orderReason)) }
            if !s.dnsChoice.isEmpty { add(Dns.apply("auto", custom: [], services: names, reason: "NetSpeed Monitor wants to put your DNS back to automatic.")) }
            if AdBlocker.blockedCount() > 0 { add(AdBlocker.apply([])) }
            return problems
        }) { [self] problems in
            if startsAtLogin { startsAtLogin = false }
            var n = settings
            n.combinedOn = false; n.bondOn = false; n.autoSwitch = false
            if problems.isEmpty { n.originalOrder = nil; n.dnsChoice = ""; n.adBlock = false; n.proxyBackup = [:] }
            settings = n
            applyBond()
            proxy.stop()
            links = []
            target = nil; applied = ""
            reloadLists()
            alert = problems.isEmpty ? "Your Mac's network settings are back to normal. You can now quit and delete the app." : problems.joined(separator: "\n")
        }
    }

    func applyTheme() { NSApp.appearance = settings.theme == 0 ? nil : NSAppearance(named: settings.theme == 1 ? .aqua : .darkAqua) }

    private func allowNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func notify(_ title: String, _ text: String) {
        guard settings.notify, Bundle.main.bundleIdentifier != nil else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    // ---------------------------------------------------------------- sample numbers for the pictures

    private func loadSample() {
        func a(_ id: String, _ kind: String, _ ms: Double, _ d: Double, _ u: Double, _ i: UInt32) -> Adapter {
            Adapter(id: id, name: id, kind: kind, bsd: "en\(i)", index: i, ipv4: "192.168.\(i).20", hasGateway: true, down: d, up: u,
                    internetOk: true, latency: ms, okStreak: 9, failStreak: 0, everOk: true)
        }
        let wave: [Double] = (0..<60).map { i in
            let x = Double(i), slow = 2.3e6 * sin(x / 5), quick = 1.2e6 * sin(x / 2.1)
            return 6.4e6 + slow + quick
        }
        let small: [Double] = wave.map { 9e5 + $0 / 14 }
        net = NetMonitor.Snapshot(adapters: [a("Ethernet", "Ethernet", 9, 4.8e6, 4.7e5, 1), a("Wi-Fi", "Wi-Fi", 14, 2.3e6, 2.2e5, 2), a("iPhone USB", "USB tethering", 38, 0, 0, 3)],
                                  activeId: "Ethernet", historyDown: wave, historyUp: small, sessionDown: 4_830_000_000, sessionUp: 412_000_000)
        settings.priority = ["Ethernet", "Wi-Fi", "iPhone USB"]
        settings.autoSwitch = true; settings.combinedOn = true; settings.adBlock = true; settings.dnsChoice = "cloudflare"
        switchStatus = "On - using Ethernet"
        for t in ["Started", "Now using Ethernet", "Combined internet on"] { log(t) }
        func r(_ id: String, _ kind: String, _ ping: Double, _ down: Double, _ up: Double) -> SpeedResult {
            SpeedResult(id: id, name: id, kind: kind, interfaces: [], ping: ping, jitter: 1, down: down, up: up, status: "Done", done: true)
        }
        results = [r("Ethernet", "Ethernet", 9, 192.6, 96.2), r("Wi-Fi", "Wi-Fi", 14, 119.8, 57.4), r("iPhone USB", "USB tethering", 38, 46.3, 18.9)]
        bestId = "Ethernet"; value = 192.6; caption = "Fastest: Ethernet"
        history = results.map { SpeedHistory.Entry(time: Date(), name: $0.name, ping: $0.ping, down: $0.down, up: $0.up) }
        links = net.adapters.map { CombinedProxy.Link(id: $0.id, name: $0.name, kind: $0.kind, index: $0.index, usable: true, active: Int($0.latency), bps: $0.down) }
        blockedNow = 148_210; fullCount = 148_143; fullDate = Date()
        adCustom = ["ads.example.com"]
        dnsNow = ["1.1.1.1", "1.0.0.1"]
        dnsTimes = ["auto": 21, "cloudflare": 8, "google": 12, "adguard": 34, "quad9": 19, "cffamily": 9, "opendns": 27]
    }
}
