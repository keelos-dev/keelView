import Foundation
import Observation
import Security

/// What the user chose. Kept in UserDefaults; the password in the Keychain.
@MainActor @Observable
final class AppSettings {
    var connection: Connection { didSet { if persist { saveConnection() } } }
    /// Seconds without a touch before the slideshow starts; 0 = never by itself.
    var idleSeconds: Int { didSet { if persist { defaults.set(idleSeconds, forKey: "idleSeconds") } } }
    /// Seconds each photo stays.
    var slideSeconds: Int { didSet { if persist { defaults.set(slideSeconds, forKey: "slideSeconds") } } }
    var shuffle: Bool { didSet { if persist { defaults.set(shuffle, forKey: "shuffle") } } }
    var showCaption: Bool { didSet { if persist { defaults.set(showCaption, forKey: "showCaption") } } }

    @ObservationIgnored private let defaults = UserDefaults.standard
    /// Off while init fills the values in (the debug overrides are not to be saved).
    @ObservationIgnored private var persist = false

    static let idleChoices = [15, 30, 60, 120, 300, 600, 1800, 0]
    static let slideChoices = [5, 10, 15, 30, 60, 300]

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["idleSeconds": 60, "slideSeconds": 10, "shuffle": true, "showCaption": true])
        var c = Connection()
        c.host = d.string(forKey: "host") ?? ""
        c.share = d.string(forKey: "share") ?? ""
        c.folder = d.string(forKey: "folder") ?? ""
        c.user = d.string(forKey: "user") ?? ""
        c.password = Keychain.read() ?? ""
        idleSeconds = d.integer(forKey: "idleSeconds")
        slideSeconds = max(2, d.integer(forKey: "slideSeconds"))
        shuffle = d.bool(forKey: "shuffle")
        showCaption = d.bool(forKey: "showCaption")
        connection = c

        #if DEBUG
        // For runs in the simulator without typing: KV_HOST, KV_SHARE, KV_FOLDER, KV_USER, KV_PASS, KV_IDLE, KV_SLIDE.
        let env = ProcessInfo.processInfo.environment
        if let host = env["KV_HOST"] {
            connection = Connection(
                host: host, share: env["KV_SHARE"] ?? "", folder: env["KV_FOLDER"] ?? "",
                user: env["KV_USER"] ?? "", password: env["KV_PASS"] ?? "")
        }
        if let v = env["KV_IDLE"].flatMap(Int.init) { idleSeconds = v }
        if let v = env["KV_SLIDE"].flatMap(Int.init) { slideSeconds = v }
        if let v = env["KV_SHUFFLE"] { shuffle = v == "1" }
        #endif
        persist = true
    }

    private func saveConnection() {
        defaults.set(connection.host, forKey: "host")
        defaults.set(connection.share, forKey: "share")
        defaults.set(connection.folder, forKey: "folder")
        defaults.set(connection.user, forKey: "user")
        Keychain.write(connection.password)
    }

    static func label(seconds: Int) -> String {
        if seconds == 0 { return String(localized: "Never") }
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.allowedUnits = seconds % 60 == 0 ? [.minute] : [.second]
        return f.string(from: TimeInterval(seconds)) ?? "\(seconds)"
    }
}

enum Keychain {
    private static var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "dev.keelos.keelview",
            kSecAttrAccount: "smb",
        ]
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ password: String) {
        SecItemDelete(query as CFDictionary)
        guard !password.isEmpty else { return }
        var q = query
        q[kSecValueData] = Data(password.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
}
