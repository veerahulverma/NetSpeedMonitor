import Foundation
import Security

struct ProxyBackup: Codable, Equatable { var url: String; var on: Bool }

struct Settings: Codable, Equatable {
    var showSpeed = true
    var useBits = false
    var coloredArrows = false
    var theme = 0                               // 0 = follow macOS, 1 = light, 2 = dark
    var notify = true
    var autoSwitch = false
    var priority: [String] = []                 // service IDs, preferred first
    var originalOrder: [String]? = nil          // macOS' own order before auto-switch changed it
    var combinedOn = false
    var combinedSticky = true
    var proxyBackup: [String: ProxyBackup] = [:]
    var bondOn = false
    var bondServer = ""
    var adBlock = false
    var adFullList = true
    var dnsChoice = ""                          // "" = never changed by the app
    var dnsCustom1 = "", dnsCustom2 = ""

    private static var url: URL { AppInfo.file("settings.json") }

    static func load() -> Settings {
        let fresh = Settings()
        guard let data = try? Data(contentsOf: url) else { return fresh }
        // Fill in anything an older version did not save.
        if let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let base = try? JSONEncoder().encode(fresh),
           var all = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any] {
            all.merge(saved) { $1 }
            if let d = try? JSONSerialization.data(withJSONObject: all), let s = try? JSONDecoder().decode(Settings.self, from: d) { return s }
        }
        // Damaged file: keep a copy and start again.
        try? data.write(to: AppInfo.file("settings-damaged.json"))
        return fresh
    }

    func save() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(self) { try? d.write(to: Settings.url, options: .atomic) }
    }
}

/// The bonding server password, kept in the macOS keychain.
enum BondPassword {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "NetSpeed Monitor bonding server",
        kSecAttrAccount as String: "bonding"]

    static func load() -> String {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    static func save(_ s: String) {
        SecItemDelete(query as CFDictionary)
        guard !s.isEmpty else { return }
        var q = query
        q[kSecValueData as String] = Data(s.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}
