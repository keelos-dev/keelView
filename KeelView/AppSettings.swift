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

    /// The slideshow as a moving strip that fills the screen, or one fitted photo at a time.
    var strip: Bool { didSet { if persist { defaults.set(strip, forKey: "strip") } } }
    /// Points per second the strip moves.
    var stripSpeed: Int { didSet { if persist { defaults.set(stripSpeed, forKey: "stripSpeed") } } }
    static let stripSpeeds = [15, 30, 60]

    /// At night the screen goes black instead of showing photos.
    var nightRest: Bool { didSet { if persist { defaults.set(nightRest, forKey: "nightRest") } } }
    /// Minutes after midnight; the night may run past midnight (from 23:00 to 7:00).
    var nightFrom: Int { didSet { if persist { defaults.set(nightFrom, forKey: "nightFrom") } } }
    var nightTo: Int { didSet { if persist { defaults.set(nightTo, forKey: "nightTo") } } }
    @ObservationIgnored private var nightForced: Bool?

    /// Whether `date` falls into the night's rest.
    func isNight(_ date: Date = Date()) -> Bool {
        if let nightForced { return nightForced }
        guard nightRest, nightFrom != nightTo else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return nightFrom < nightTo ? (nightFrom..<nightTo).contains(now) : (now >= nightFrom || now < nightTo)
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    /// Off while init fills the values in (the debug overrides are not to be saved).
    @ObservationIgnored private var persist = false

    static let idleChoices = [15, 30, 60, 120, 300, 600, 1800, 0]
    static let slideChoices = [5, 10, 15, 30, 60, 300]

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["idleSeconds": 60, "slideSeconds": 10, "shuffle": true, "showCaption": true, "strip": true, "stripSpeed": 30,
                              "nightRest": true, "nightFrom": 23 * 60, "nightTo": 7 * 60])
        var c = Connection()
        c.host = d.string(forKey: "host") ?? ""
        c.share = d.string(forKey: "share") ?? ""
        c.folder = d.string(forKey: "folder") ?? ""
        c.user = d.string(forKey: "user") ?? ""
        c.password = Keychain.read("smb") ?? ""
        c.kind = Connection.Kind(rawValue: d.string(forKey: "kind") ?? "") ?? .smb
        c.url = d.string(forKey: "url") ?? ""
        c.spki = d.string(forKey: "spki") ?? ""
        c.device = d.string(forKey: "device") ?? ""
        c.name = d.string(forKey: "name") ?? ""
        c.token = Keychain.read("token") ?? ""
        idleSeconds = d.integer(forKey: "idleSeconds")
        slideSeconds = max(2, d.integer(forKey: "slideSeconds"))
        shuffle = d.bool(forKey: "shuffle")
        showCaption = d.bool(forKey: "showCaption")
        strip = d.bool(forKey: "strip")
        stripSpeed = max(5, d.integer(forKey: "stripSpeed"))
        nightRest = d.bool(forKey: "nightRest")
        nightFrom = d.integer(forKey: "nightFrom")
        nightTo = d.integer(forKey: "nightTo")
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
        // KV_STYLE=strip|pages
        if let v = env["KV_STYLE"] { strip = v == "strip" }
        if let v = env["KV_SPEED"].flatMap(Int.init) { stripSpeed = v }
        // KV_NIGHT=on|off: it is night (or day) whatever the clock says.
        if let v = env["KV_NIGHT"] { nightForced = v == "on" }
        #endif
        persist = true
    }

    private func saveConnection() {
        defaults.set(connection.host, forKey: "host")
        defaults.set(connection.share, forKey: "share")
        defaults.set(connection.folder, forKey: "folder")
        defaults.set(connection.user, forKey: "user")
        Keychain.write(connection.password, "smb")
        defaults.set(connection.kind.rawValue, forKey: "kind")
        defaults.set(connection.url, forKey: "url")
        defaults.set(connection.spki, forKey: "spki")
        defaults.set(connection.device, forKey: "device")
        defaults.set(connection.name, forKey: "name")
        Keychain.write(connection.token, "token")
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
    private static func query(_ account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "dev.keelos.keelview",
            kSecAttrAccount: account,
        ]
    }

    static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ secret: String, _ account: String) {
        SecItemDelete(query(account) as CFDictionary)
        guard !secret.isEmpty else { return }
        var q = query(account)
        q[kSecValueData] = Data(secret.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
}
