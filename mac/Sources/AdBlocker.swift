import Foundation
import CryptoKit

/// Blocks ads for every browser and app through /etc/hosts. Only the app's own marked section is ever changed.
enum AdBlocker {
    static let listUrl = URL(string: "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts")!
    static let begin = "# >>> NetSpeed Monitor ad blocker - managed automatically, do not edit >>>"
    static let end = "# <<< NetSpeed Monitor ad blocker <<<"
    static var hostsPath: String { ProcessInfo.processInfo.environment["NSM_HOSTS"] ?? "/etc/hosts" }

    static let custom = DomainFile(name: "adblock-custom.txt"), allowed = DomainFile(name: "adblock-allow.txt"), full = DomainFile(name: "adblock-full.txt")

    /// Never blocked: what macOS and this app need.
    static let protected: Set<String> = ["apple.com", "icloud.com", "icloud-content.com", "mzstatic.com", "cdn-apple.com", "aaplimg.com",
                                         "apple-dns.net", "cloudflare.com", "github.com", "githubusercontent.com", "localhost"]

    static func withWww(_ d: String) -> [String] { d.hasPrefix("www.") ? [d] : [d, "www." + d] }

    static func parse(_ text: String) -> [String] {
        var out: Set<String> = []
        text.enumerateLines { line, _ in
            guard line.hasPrefix("0.0.0.0 ") else { return }
            if let d = line.dropFirst(8).split(whereSeparator: { " \t#".contains($0) }).first?.lowercased(), d != "0.0.0.0", Domains.isValid(d) { out.insert(d) }
        }
        return out.sorted()
    }

    /// Downloads the open-source StevenBlack list. Returns the number of domains.
    static func download() throws -> Int {
        var result: Result<Data, Error> = .failure(AppError("No answer"))
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: URLRequest(url: listUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)) { d, r, e in
            if let d, (r as? HTTPURLResponse)?.statusCode == 200 { result = .success(d) } else { result = .failure(e ?? AppError("The list could not be downloaded")) }
            done.signal()
        }.resume()
        done.wait()
        let list = parse(String(decoding: try result.get(), as: UTF8.self))
        if list.count < 1000 { throw AppError("The downloaded list looks incomplete") }
        full.save(list)
        return list.count
    }

    static func domains(fullList: Bool) -> [String] {
        var all = Set(Lists.basicAds).union(custom.load())
        if fullList { all.formUnion(full.load()) }
        all.subtract(allowed.load())
        return all.filter { Domains.isValid($0) && !Domains.matches($0, protected) }.sorted()
    }

    /// The new hosts file: everything that is not ours, unchanged, then our section.
    static func merge(_ existing: String, _ domains: [String]) -> String {
        var kept: [String] = [], inside = false
        for l in existing.components(separatedBy: "\n") {
            if l == begin { inside = true } else if l == end { inside = false } else if !inside { kept.append(l) }
        }
        while kept.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { kept.removeLast() }
        // Both address types, otherwise macOS still asks the internet for the IPv6 one.
        if !domains.isEmpty { kept += ["", begin] + domains.flatMap { ["0.0.0.0 \($0)", ":: \($0)"] } + [end] }
        return kept.joined(separator: "\n") + "\n"
    }

    static func blockedCount() -> Int {
        guard let s = try? String(contentsOfFile: hostsPath, encoding: .utf8), let b = s.range(of: begin) else { return 0 }
        return s[b.upperBound...].components(separatedBy: "\n0.0.0.0 ").count - 1
    }

    /// Writes our section (or removes it when the list is empty). macOS asks for the password.
    static func apply(_ domains: [String]) -> (ok: Bool, message: String) {
        // Read as bytes first: a hosts file we cannot understand must not be replaced.
        guard let old = try? String(contentsOfFile: hostsPath, encoding: .utf8) else { return (false, "The hosts file could not be read") }
        let backup = AppInfo.file("hosts.backup")
        if !FileManager.default.fileExists(atPath: backup.path) { try? old.write(to: backup, atomically: true, encoding: .utf8) }
        let new = Data(merge(old, domains).utf8), tmp = AppInfo.file("hosts.new")
        do { try new.write(to: tmp, options: .atomic) } catch { return (false, error.localizedDescription) }
        defer { try? FileManager.default.removeItem(at: tmp) }
        // Copied first, then checked, so nothing can swap the file between our writing it and root using it.
        let sum = SHA256.hash(data: new).map { String(format: "%02x", $0) }.joined()
        let h = Shell.quote(hostsPath), t = Shell.quote(hostsPath + ".nsm-new")
        let script = "/bin/cp \(Shell.quote(tmp.path)) \(t) && [ \"$(/usr/bin/shasum -a 256 < \(t) | /usr/bin/cut -c1-64)\" = \(sum) ] " +
            "&& /usr/sbin/chown root:wheel \(t) && /bin/chmod 644 \(t) && /bin/mv -f \(t) \(h) " +
            "&& { /usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder; true; }"
        return Shell.runAsRoot(script, reason: domains.isEmpty ? "NetSpeed Monitor wants to stop blocking ads." : "NetSpeed Monitor wants to update the list of blocked ad sites.")
    }
}
