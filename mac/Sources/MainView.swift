import SwiftUI

struct MainView: View {
    @EnvironmentObject var core: AppCore
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(nsImage: IconArt.image(28)).accessibilityHidden(true)
                    Text(AppInfo.name).font(.system(size: 13, weight: .semibold))
                }.padding(.horizontal, 10).padding(.top, 38).padding(.bottom, 14)
                ForEach(AppCore.Page.allCases) { p in
                    Button { core.page = p } label: {
                        HStack(spacing: 12) {
                            Image(systemName: p.icon).frame(width: 20)
                            Text(p.rawValue)
                            Spacer()
                        }
                        .font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
                        .background(core.page == p ? Color.selected : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(alignment: .leading) { if core.page == p { Capsule().fill(Color.accent).frame(width: 3, height: 16) } }
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(core.page == p ? .isSelected : [])
                }
                Spacer()
                Text("Version \(AppInfo.version)").font(.system(size: 11)).foregroundStyle(Color.muted).padding(12)
            }
            .padding(.horizontal, 10).frame(width: 214)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { page }
                    .padding(.horizontal, 26).padding(.top, 38).padding(.bottom, 26).frame(maxWidth: 920, alignment: .leading).frame(maxWidth: .infinity)
            }.id(core.page)
        }
        .foregroundStyle(Color.ink).background(Color.page).tint(.accent).ignoresSafeArea()
        .alert(AppInfo.name, isPresented: Binding(get: { core.alert != nil }, set: { if !$0 { core.alert = nil } })) { Button("OK") {} } message: { Text(core.alert ?? "") }
    }

    @ViewBuilder private var page: some View {
        switch core.page {
        case .dashboard: Dashboard()
        case .speed: SpeedPage()
        case .connections: ConnectionsPage()
        case .combined: CombinedPage()
        case .ads: AdsPage()
        case .dns: DnsPage()
        case .settings: SettingsPage()
        case .about: AboutPage()
        }
    }
}

struct Title: View {
    let title: String, text: String
    init(_ t: String, _ s: String) { title = t; text = s }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 26, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }.padding(.bottom, 8)
    }
}

struct Dashboard: View {
    @EnvironmentObject var core: AppCore
    private var bits: Bool { core.settings.useBits }

    private func tile(_ icon: String, _ color: Color, _ title: String, _ value: String, _ note: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) { IconTile(name: icon, color: color); Text(title).font(.system(size: 13)).foregroundStyle(Color.muted) }
                Text(value).font(.system(size: 26, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                Text(note).font(.system(size: 11)).foregroundStyle(Color.muted).lineLimit(1)
            }
        }
    }

    var body: some View {
        let n = core.net, a = core.active
        Title("Dashboard", a.map { "Connected to the internet via \($0.name)" } ?? "No internet connection")
        HStack(spacing: 12) {
            tile("arrow.down", .down, "Download", Format.speed(n.down, bits: bits), "Peak \(Format.speed(n.historyDown.max() ?? 0, bits: bits))  ·  last minute")
            tile("arrow.up", .up, "Upload", Format.speed(n.up, bits: bits), "Peak \(Format.speed(n.historyUp.max() ?? 0, bits: bits))  ·  last minute")
            tile("timer", .accent, "Latency", Format.ms(a?.latency ?? -1), a.map { "\($0.name)  ·  \($0.kind)" } ?? "-")
        }
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Live traffic").font(.system(size: 13, weight: .semibold))
                        Note("Last 60 seconds, all connections")
                    }
                    Spacer()
                    ForEach([("Download", Color.down), ("Upload", Color.up)], id: \.0) { t, c in
                        Circle().fill(c).frame(width: 7, height: 7).padding(.leading, 8)
                        Note(t)
                    }
                }
                Chart(down: n.historyDown, up: n.historyUp, bits: bits).frame(height: 190)
            }
        }
        HStack(alignment: .top, spacing: 12) {
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    Text("This session").font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 40) {
                        ForEach([("Downloaded", n.sessionDown), ("Uploaded", n.sessionUp)], id: \.0) { t, v in
                            VStack(alignment: .leading, spacing: 4) { Note(t); Text(Format.bytes(v)).font(.system(size: 18, weight: .semibold)).monospacedDigit() }
                        }
                    }
                    HStack {
                        Button { core.page = .speed; core.startTest() } label: { Label("Run speed test", systemImage: "gauge.with.dots.needle.67percent") }.buttonStyle(Accent())
                        Button("Connections") { core.page = .connections }.controlSize(.large)
                    }
                }.frame(height: 140, alignment: .top)
            }
            Card {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Recent activity").font(.system(size: 13, weight: .semibold)).padding(.bottom, 4)
                    ForEach(core.logs.prefix(5)) { l in
                        HStack(spacing: 10) { Text(l.time).monospacedDigit(); Text(l.text).lineLimit(1).help(l.text) }.font(.system(size: 12)).foregroundStyle(Color.muted)
                    }
                }.frame(height: 140, alignment: .top)
            }
        }
    }
}

/// Gauge, start button and one row for each network. Used by the page and by the menu bar window.
struct SpeedPanel: View {
    @EnvironmentObject var core: AppCore
    var body: some View {
        Card {
            VStack(spacing: 14) {
                Gauge(value: core.value, phase: core.phase, caption: core.caption, testing: core.testing)
                Button { core.toggleTest() } label: {
                    Label(core.testing ? "Stop" : core.results.contains { $0.done || $0.failed } ? "Test again" : "Start test",
                          systemImage: core.testing ? "stop.fill" : core.results.isEmpty ? "play.fill" : "arrow.clockwise")
                }.buttonStyle(Accent())
            }.frame(maxWidth: .infinity)
        }
        if !core.results.isEmpty { Heading("Results") }
        ForEach(core.results) { r in
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        IconTile(name: icon(forKind: r.kind))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text(r.name).font(.system(size: 13, weight: .semibold)); if core.bestId == r.id { Pill(text: "FASTEST") } }
                            Text("\(r.kind)  ·  \(r.status)").font(.system(size: 12)).foregroundStyle(r.failed ? Color.bad : r.running ? Color.accent : Color.muted)
                        }
                    }
                    HStack {
                        ForEach([("PING", Format.ms(r.ping), Color.ink), ("DOWNLOAD", Format.mbps(r.down), Color.down), ("UPLOAD", Format.mbps(r.up), Color.up)], id: \.0) { t, v, c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t).font(.system(size: 10)).foregroundStyle(Color.muted)
                                Text(v).font(.system(size: 14, weight: .semibold)).foregroundStyle(c).monospacedDigit()
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

struct SpeedPage: View {
    @EnvironmentObject var core: AppCore
    private static let date: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f }()
    var body: some View {
        Title("Speed test", "Measures ping, download and upload for every connected network separately. Server: Cloudflare.")
        SpeedPanel()
        HStack {
            Heading("History")
            Spacer()
            Button("Open as a table") { NSWorkspace.shared.open(SpeedHistory.url) }.disabled(core.history.isEmpty)
            Button("Clear") { core.clearHistory() }.disabled(core.history.isEmpty)
        }
        Card {
            if core.history.isEmpty { Note("No tests yet. Every result is saved here with its date and time.") } else {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                    GridRow { ForEach(["DATE & TIME", "CONNECTION", "PING", "DOWNLOAD", "UPLOAD"], id: \.self) { Text($0).font(.system(size: 10)).foregroundStyle(Color.muted) } }
                    ForEach(core.history.prefix(30)) { h in
                        GridRow {
                            Text(SpeedPage.date.string(from: h.time)).foregroundStyle(Color.muted)
                            Text(h.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(Format.ms(h.ping))
                            Text(Format.mbps(h.down)).foregroundStyle(Color.down)
                            Text(Format.mbps(h.up)).foregroundStyle(Color.up)
                        }.font(.system(size: 12)).monospacedDigit()
                    }
                }
            }
        }
    }
}

struct ConnectionsPage: View {
    @EnvironmentObject var core: AppCore
    var body: some View {
        let list = core.ordered
        Title("Connections", "Put your connections in order of preference. With auto-switch on, your Mac always uses the highest one that has working internet, and falls back automatically.")
        Card {
            Row(icon: "arrow.triangle.2.circlepath", title: "Auto-switch", detail: core.switchStatus) {
                Toggle("Auto-switch", isOn: Binding(get: { core.settings.autoSwitch }, set: core.setAutoSwitch)).toggleStyle(.switch).labelsHidden()
            }
        }
        if core.switchNeedsPermission {
            Card {
                Row(icon: "exclamationmark.triangle", title: "macOS needs your permission", detail: "Your Mac asks for a password before the order of networks can change.", color: .warn) {
                    Button("Allow") { core.allowSwitching() }
                }
            }
        }
        Heading("Priority (top = preferred)")
        if list.isEmpty { Card { Note("No networks found.") } }
        ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
            Card(padding: 14) {
                HStack(spacing: 14) {
                    Text("\(i + 1)").foregroundStyle(Color.muted).frame(width: 14)
                    IconTile(name: icon(forKind: a.kind), color: a.isUp ? .accent : .muted)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(a.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        HStack(spacing: 8) {
                            if !a.isUp { Pill(text: "Not connected", color: .muted) }
                            else if a.internetOk == false { Pill(text: "No internet", color: .bad) }
                            else if a.id == core.net.activeId { Pill(text: "In use", color: .accent) }
                            else { Pill(text: "Connected") }
                            Note(a.kind + (a.latency >= 0 ? "  ·  " + Format.ms(a.latency) : ""))
                        }
                    }
                    Spacer()
                    ForEach([("DOWN", a.down, Color.down), ("UP", a.up, Color.up)], id: \.0) { t, v, c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t).font(.system(size: 10)).foregroundStyle(Color.muted)
                            Text(Format.speed(v, bits: core.settings.useBits)).font(.system(size: 13, weight: .semibold)).foregroundStyle(c).monospacedDigit()
                        }.frame(width: 84, alignment: .leading)
                    }
                    Button { core.move(a.id, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(i == 0).accessibilityLabel("Move \(a.name) up")
                    Button { core.move(a.id, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).disabled(i == list.count - 1).accessibilityLabel("Move \(a.name) down")
                    Button("Use") { core.use(a.id) }.disabled(!a.isUp)
                }
            }
        }
    }
}

/// A text field to add a site, and the list with remove buttons.
struct SiteList: View {
    let items: [String], button: String, change: ([String]) -> Void
    var add: (String) -> [String] = { [$0] }
    @State private var text = ""
    @State private var wrong = false
    private func submit() {
        guard let d = Domains.normalize(text) else { wrong = !text.isEmpty; return }
        change(Array(Set(items + add(d))))
        text = ""
        wrong = false
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("example.com", text: $text).textFieldStyle(.roundedBorder).onSubmit(submit)
                Button(button, action: submit)
            }
            if wrong { Text("Enter a website, for example example.com").font(.system(size: 12)).foregroundStyle(Color.bad) }
            if !items.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(items, id: \.self) { d in
                            HStack {
                                Text(d).font(.system(size: 12)).textSelection(.enabled)
                                Spacer()
                                Button { change(items.filter { $0 != d }) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Remove \(d)")
                            }
                        }
                    }.padding(.trailing, 14)
                }.frame(height: min(150, CGFloat(items.count) * 22 + 4))
            }
        }
    }
}

struct CombinedPage: View {
    @EnvironmentObject var core: AppCore
    var body: some View {
        let on = core.settings.combinedOn, used = core.links.filter(\.usable), total = core.links.map(\.bps).reduce(0, +)
        Title("Combined internet", "Uses all your connected networks at the same time to speed up browsing and downloads.")
        Card {
            Row(icon: "arrow.up.arrow.down", title: "Combine connections", detail: !on ? "Off" : "On - \(used.count) network\(used.count == 1 ? "" : "s") in use") {
                if core.busy.contains("combined") { ProgressView().controlSize(.small) }
                Toggle("Combine connections", isOn: Binding(get: { on }, set: { core.setCombined($0) })).toggleStyle(.switch).labelsHidden().disabled(core.busy.contains("combined"))
            }
        }
        if core.net.adapters.filter(\.isUp).count < 2 {
            Card { Row(icon: "info.circle", title: "Connect a second network", detail: "For example Wi-Fi plus Ethernet, or USB tethering from your phone.") {} }
        }
        if on {
            Heading("Networks")
            ForEach(core.links) { l in
                Card(padding: 14) {
                    HStack(spacing: 14) {
                        IconTile(name: icon(forKind: l.kind), color: l.usable ? .accent : .muted)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text(l.name).font(.system(size: 13, weight: .semibold)); Pill(text: l.usable ? "In use" : "Not available", color: l.usable ? .down : .muted) }
                            ProgressView(value: total > 0 ? min(1, max(0, l.bps / total)) : 0).tint(.accent).accessibilityLabel("Share of traffic")
                            Note("\(l.active) open connection\(l.active == 1 ? "" : "s")")
                        }
                        Text(Format.speed(l.bps, bits: core.settings.useBits)).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.down).monospacedDigit().frame(width: 90, alignment: .trailing)
                    }
                }
            }
        }
        Heading("Options")
        Card {
            Row(icon: "lock", title: "Keep each website on one network",
                detail: "Recommended. Every part of a website stays on one network for 12 hours, so sites that check your IP keep you signed in. Different websites still use all networks.") {
                Toggle("Keep each website on one network", isOn: Binding(get: { core.settings.combinedSticky }, set: core.setSticky)).toggleStyle(.switch).labelsHidden()
            }
        }
        BondCard()
        Heading("Speed boost sites")
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Note("Every connection to these sites is spread over all your networks, so a single site gets the combined speed. Only add sites you don't log in to.")
                SiteList(items: core.boostList, button: "Add", change: { core.setRules(boost: $0) })
                Button("Restore the default list") { core.setRules(boost: Lists.speedBoost) }.buttonStyle(.link)
            }
        }
        Heading("Sites that never use combining")
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Note("These sites always use your normal connection, so their IP address never changes. Add your bank, or any site that signs you out while combining is on.")
                SiteList(items: core.neverList, button: "Add", change: { core.setRules(never: $0) })
                Button("Restore the default list") { core.setRules(never: Lists.neverCombine) }.buttonStyle(.link)
            }
        }
        Heading("How it works")
        Card { Note("Every new connection from your browser and apps is sent over the least busy network. Pages, streaming and downloads that open several connections get the speed of all networks together. It uses macOS' own automatic proxy setting, which covers Safari, Chrome and most apps. Apps that ignore that setting, such as some games and Terminal commands, keep using one network. If NetSpeed Monitor stops for any reason, your normal settings come back automatically.") }
    }
}

struct BondCard: View {
    @EnvironmentObject var core: AppCore
    @State private var guide = false
    private static let steps = [
        "Sign up at cloud.oracle.com (free; a card is asked only to verify you) and choose a home region near you.",
        "Compute > Instances > Create instance. Image: Ubuntu 22.04. Shape: Ampere A1 (Always Free). Save the SSH key it offers, then Create.",
        "Open the port: on the instance page click the Subnet > Default Security List > Add Ingress Rule: Source 0.0.0.0/0, TCP, destination port 8443.",
        "Click Save server script above, then in Terminal: scp -i KEY_FILE nsm-bond-server.py ubuntu@SERVER_IP:~",
        "Connect with ssh -i KEY_FILE ubuntu@SERVER_IP and paste the command from Copy install command.",
        "Enter SERVER_IP:8443 and the same password here, and click Save & connect."]

    var body: some View {
        Heading("Bonding server (one IP + full combined speed)")
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Row(icon: "cloud", title: "Use my bonding server", detail: core.settings.bondOn ? (core.bondStatus.isEmpty ? "On" : core.bondStatus) : "Off") {
                    Toggle("Use my bonding server", isOn: Binding(get: { core.settings.bondOn }, set: core.setBond)).toggleStyle(.switch).labelsHidden()
                }
                Note("Sends every connection over all your networks to your own server, which joins them and talks to websites from its one IP. Even a single download gets the combined speed. If the server can't be reached, normal Combined internet is used.")
                HStack {
                    TextField("Server address (SERVER_IP:8443)", text: $core.settings.bondServer).textFieldStyle(.roundedBorder)
                    SecureField("Password", text: $core.bondPassword).textFieldStyle(.roundedBorder)
                    Button("Save & connect") { core.saveBond() }
                }
                HStack {
                    Button("Save server script...") {
                        guard let from = Bundle.main.url(forResource: "nsm-bond-server", withExtension: "py") else { return }
                        let p = NSSavePanel()
                        p.nameFieldStringValue = "nsm-bond-server.py"
                        if p.runModal() == .OK, let to = p.url {
                            do { try Data(contentsOf: from).write(to: to) } catch { core.alert = error.localizedDescription }
                        }
                    }
                    Button("Copy install command") {
                        NSPasteboard.general.clearContents()
                        let pw = core.bondPassword.isEmpty ? "YOUR_PASSWORD" : Shell.quote(core.bondPassword)
                        NSPasteboard.general.setString("sudo python3 nsm-bond-server.py --install --password \(pw)", forType: .string)
                    }
                }
                DisclosureGroup("How to set up a free server (Oracle Cloud, about 15 minutes)", isExpanded: $guide) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(BondCard.steps.enumerated()), id: \.offset) { i, s in Note("\(i + 1).  \(s)").textSelection(.enabled) }
                        Note("Some banks and streaming apps block server addresses; keep them in Sites that never use combining.")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }.font(.system(size: 12))
            }
        }
    }
}

struct AdsPage: View {
    @EnvironmentObject var core: AppCore
    var body: some View {
        let s = core.settings, working = !core.busy.isDisjoint(with: ["ads", "list"])
        Title("Ad blocker", "Blocks ad, tracker and malware websites for every browser and app on this Mac.")
        Card {
            Row(icon: "shield", title: "Block ads", detail: core.busy.contains("ads") ? "Working..." : s.adBlock && core.blockedNow > 0 ? "On - \(core.blockedNow.formatted()) domains blocked" : "Off. Your Mac asks for your password when you change this.") {
                if working { ProgressView().controlSize(.small) }
                Toggle("Block ads", isOn: Binding(get: { s.adBlock }, set: core.setAdBlock)).toggleStyle(.switch).labelsHidden().disabled(working)
            }
        }
        Heading("Blocklist")
        Card {
            VStack(spacing: 16) {
                Row(icon: "list.bullet", title: "Protection level", detail: "Full: the open-source StevenBlack list. Basic: a small built-in list, no download.") {
                    Picker("Protection level", selection: Binding(get: { s.adFullList }, set: core.setFullList)) { Text("Full").tag(true); Text("Basic").tag(false) }
                        .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(working)
                }
                Row(icon: "arrow.down.circle", title: "Full list", detail: core.fullDate.map { "\(core.fullCount.formatted()) domains, updated \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not downloaded yet") {
                    Button("Update now") { core.updateFullList() }.disabled(working)
                }
            }
        }
        Heading("My blocked domains")
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Note("Add any website or ad server to block it, for example ads.example.com. The www. version is blocked too.")
                SiteList(items: core.adCustom, button: "Block", change: { core.editAds(custom: $0) }, add: AdBlocker.withWww).disabled(working)
            }
        }
        Heading("Allowed domains")
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Note("If a website or app stops working, add its domain here so it is never blocked.")
                SiteList(items: core.adAllowed, button: "Allow", change: { core.editAds(allowed: $0) }, add: AdBlocker.withWww).disabled(working)
            }
        }
        Note("Ads served from the same website as the content, such as YouTube video ads, can't be blocked this way. Browsers that use their own secure DNS may skip it.")
    }
}

struct DnsPage: View {
    @EnvironmentObject var core: AppCore
    var body: some View {
        let now = Dns.identify(core.dnsNow), chosen = core.settings.dnsChoice.isEmpty ? now : core.settings.dnsChoice
        let fastest = core.dnsTimes.filter { $0.value > 0 }.min { $0.value < $1.value }?.key
        Title("DNS", "Choose which DNS servers your Mac uses to find websites. A faster or filtering DNS can speed up browsing, block ads or improve privacy.")
        Card {
            Row(icon: "globe", title: "DNS in use now", detail: core.dnsNow.isEmpty ? "-" : core.dnsNow.prefix(2).joined(separator: "  ·  ")) {
                if !core.busy.isDisjoint(with: ["dns", "dnstest"]) { ProgressView().controlSize(.small) }
                Button("Test speed") { core.testDns() }.disabled(core.busy.contains("dnstest"))
            }
        }
        Heading("Choose a DNS")
        ForEach(Dns.providers) { p in
            Button { if p.id != "custom" { core.setDns(p.id) } } label: {
                Card(padding: 14) {
                    HStack(spacing: 14) {
                        Image(systemName: chosen == p.id ? "largecircle.fill.circle" : "circle").foregroundStyle(chosen == p.id ? Color.accent : Color.muted).font(.system(size: 16))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack { Text(p.name).font(.system(size: 13, weight: .semibold)); if fastest == p.id { Pill(text: "FASTEST") } }
                            Note(p.detail + (p.addresses.isEmpty ? "" : "  " + p.addresses))
                            if p.id == "custom" {
                                HStack {
                                    TextField("First server", text: $core.settings.dnsCustom1).textFieldStyle(.roundedBorder)
                                    TextField("Second server (optional)", text: $core.settings.dnsCustom2).textFieldStyle(.roundedBorder)
                                    Button("Apply") { core.setDns("custom") }
                                }.padding(.top, 4)
                            }
                        }
                        Spacer()
                        if let t = core.dnsTimes[p.id] { Text(t > 0 ? Format.ms(t) : "No answer").font(.system(size: 13, weight: .semibold)).foregroundStyle(t > 0 ? Color.down : Color.muted) }
                    }.contentShape(Rectangle())
                }
            }.buttonStyle(.plain).disabled(core.busy.contains("dns"))
        }
        Note("Applies to every network on this Mac. Choose Automatic to go back to your provider's DNS.")
    }
}

struct SettingsPage: View {
    @EnvironmentObject var core: AppCore
    var body: some View {
        Title("Settings", "Menu bar, theme and startup.")
        Heading("Menu bar")
        Card {
            VStack(spacing: 16) {
                Row(icon: "menubar.rectangle", title: "Show speed in the menu bar", detail: "Turn off to show only a small icon. Click it to run a speed test.") {
                    Toggle("Show speed", isOn: $core.settings.showSpeed).toggleStyle(.switch).labelsHidden()
                }
                Row(icon: "speedometer", title: "Units", detail: "Bytes (MB/s, like downloads) or bits (Mbps, like internet plans).") {
                    Picker("Units", selection: $core.settings.useBits) { Text("MB/s").tag(false); Text("Mbps").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Row(icon: "paintpalette", title: "Coloured arrows", detail: "Green download and orange upload arrows.") {
                    Toggle("Coloured arrows", isOn: $core.settings.coloredArrows).toggleStyle(.switch).labelsHidden()
                }
            }
        }
        Heading("App")
        Card {
            VStack(spacing: 16) {
                Row(icon: "circle.lefthalf.filled", title: "Theme", detail: "System follows your Mac's light / dark setting.") {
                    Picker("Theme", selection: Binding(get: { core.settings.theme }, set: { core.settings.theme = $0; core.applyTheme() })) {
                        Text("System").tag(0); Text("Light").tag(1); Text("Dark").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Row(icon: "power", title: "Open at login", detail: "Starts in the menu bar when you sign in.") {
                    Toggle("Open at login", isOn: Binding(get: { core.startsAtLogin }, set: { core.startsAtLogin = $0 })).toggleStyle(.switch).labelsHidden()
                }
                Row(icon: "bell", title: "Notifications", detail: "Tell me when auto-switch changes the connection.") {
                    Toggle("Notifications", isOn: $core.settings.notify).toggleStyle(.switch).labelsHidden()
                }
            }
        }
        Heading("Before you delete the app")
        Card {
            Row(icon: "arrow.uturn.backward", title: "Undo all changes", detail: "Turns everything off and puts your network order, proxy, DNS and hosts file back to normal.") {
                Button("Undo all") { core.resetMac() }.disabled(!core.busy.isEmpty)
            }
        }
    }
}

struct AboutPage: View {
    @State private var photo: NSImage?
    var body: some View {
        Title("About", "")
        Card {
            HStack(spacing: 18) {
                Image(nsImage: IconArt.image(64)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(AppInfo.name).font(.system(size: 18, weight: .semibold))
                    Note("Version \(AppInfo.version) for Mac")
                    Note("Live upload and download speed in your menu bar, a speed test for every connection, and automatic switching to the connection you prefer.")
                }
            }
        }
        Card {
            HStack(spacing: 18) {
                Group { if let photo { Image(nsImage: photo).resizable() } else { Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.muted) } }
                    .frame(width: 64, height: 64).clipShape(Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Note("Created by")
                    Text("Rahul Verma").font(.system(size: 16, weight: .semibold))
                    Note("Khakhreru, Fatehpur, India")
                    HStack(spacing: 14) {
                        Link("irahul.net", destination: URL(string: "https://irahul.net")!)
                        Link("GitHub", destination: URL(string: "https://github.com/" + AppInfo.gitHubUser)!)
                    }.font(.system(size: 12))
                }
            }
        }
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Text("Open source").font(.system(size: 13, weight: .semibold))
                Note("NetSpeed Monitor is free and open-source software under the MIT License. Speed tests use Cloudflare's public speed test service (speed.cloudflare.com).")
                Link("Source code", destination: URL(string: AppInfo.repoUrl)!).font(.system(size: 12))
            }
        }
        .task {
            guard photo == nil, let u = URL(string: "https://github.com/\(AppInfo.gitHubUser).png?size=256"),
                  let (d, _) = try? await URLSession.shared.data(from: u) else { return }
            photo = NSImage(data: d)
        }
    }
}

/// The small window that opens from the menu bar.
struct FlyoutView: View {
    @EnvironmentObject var core: AppCore
    var expand: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: IconArt.image(26)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Speed test").font(.system(size: 14, weight: .semibold))
                    let n = core.net.adapters.filter(\.isUp).count
                    Note("\(n) connected network\(n == 1 ? "" : "s")")
                }
                Spacer()
                Button(action: expand) { Image(systemName: "arrow.up.left.and.arrow.down.right") }.buttonStyle(.borderless).help("Open the full app").accessibilityLabel("Open the full app")
            }
            ScrollView { VStack(alignment: .leading, spacing: 10) { SpeedPanel() } }
        }
        .padding(16).frame(width: 340, height: 560).foregroundStyle(Color.ink).background(Color.page).tint(.accent)
    }
}
