import Foundation

/// Every 5 seconds checks which networks really reach the internet and, when switched on, puts the preferred
/// working one first in macOS' own service order. Falls back when it goes offline and returns when it is back.
final class AutoSwitcher {
    struct Choice: Equatable { var id: String; var reason: String? }

    /// Which network to use. `up` is in the order the user prefers.
    static func choose(_ up: [Adapter], current: String?, forced: String?) -> Choice? {
        if let f = up.first(where: { $0.id == forced && $0.okStreak >= 1 }) { return Choice(id: f.id, reason: "Selected by you") }
        let cur = up.firstIndex { $0.id == current }
        if let c = cur, up[c].everOk, up[c].failStreak < 2 {
            // The current one is fine: only go back to a preferred one that has been stable again.
            if let better = up[..<c].first(where: { $0.okStreak >= 2 }) {
                return Choice(id: better.id, reason: "\(better.name) is back online (higher priority)")
            }
            return Choice(id: up[c].id, reason: nil)
        }
        if let ok = up.first(where: { $0.okStreak >= 1 }) {
            return Choice(id: ok.id, reason: cur.map { "\(up[$0].name) lost internet" })
        }
        return cur == nil ? up.first.map { Choice(id: $0.id, reason: nil) } : nil     // nothing works: keep what we have
    }

    private let targets = ["1.1.1.1", "8.8.8.8", "9.9.9.9"]

    /// Checks every connected network at the same time.
    func checkHealth(_ monitor: NetMonitor) {
        let list = monitor.snapshot.adapters.filter(\.isUp)
        var ms = [Double](repeating: -1, count: list.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            for t in targets {
                let r = Net.ping(t, interface: list[i].index, timeout: 2.5)
                if r >= 0 { lock.lock(); ms[i] = r; lock.unlock(); return }
            }
        }
        monitor.update { a in
            guard let i = list.firstIndex(where: { $0.id == a.id }), a.isUp else {
                a.okStreak = 0; a.failStreak = 0; a.latency = -1; a.everOk = false; a.internetOk = nil
                return
            }
            a.latency = ms[i]
            a.internetOk = ms[i] >= 0
            if ms[i] >= 0 { a.okStreak += 1; a.failStreak = 0; a.everOk = true } else { a.failStreak += 1; a.okStreak = 0 }
        }
    }
}

/// Changes macOS network settings through Apple's own networksetup tool.
enum NetworkSetup {
    static let tool = "/usr/sbin/networksetup"

    /// networksetup often prints an error but still exits with 0.
    static func failed(_ r: (code: Int32, out: String)) -> Bool {
        r.code != 0 || r.out.contains("** Error") || r.out.lowercased().contains("requires admin") || r.out.contains("not a recognized")
    }

    /// Runs the changes as the signed-in user; asks for the Mac password only if macOS refuses and `reason` is given.
    static func apply(_ commands: [[String]], reason: String?) -> (ok: Bool, message: String) {
        for (i, c) in commands.enumerated() {
            let r = Shell.run(tool, c)
            if !failed(r) { continue }
            guard let reason else { return (false, r.out.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let script = commands[i...].map { ([tool] + $0).map(Shell.quote).joined(separator: " ") }.joined(separator: " && ")
            return Shell.runAsRoot(script, reason: reason)
        }
        return (true, "")
    }

    /// Every service name in macOS' order (switched-off ones too).
    static func serviceOrder() -> [String] {
        Shell.run(tool, ["-listallnetworkservices"]).out.split(separator: "\n").dropFirst()
            .map { $0.hasPrefix("*") ? String($0.dropFirst()) : String($0) }
    }

    static func setOrder(_ first: [String], reason: String?) -> (ok: Bool, message: String) {
        let now = serviceOrder()
        let front = first.filter(now.contains)
        let order = front + now.filter { !front.contains($0) }
        if order == now { return (true, "") }
        return apply([["-ordernetworkservices"] + order], reason: reason)
    }
}
