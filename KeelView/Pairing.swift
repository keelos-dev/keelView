import Foundation
import UIKit

/// What the pairing code on the keelNAS page says (docs/protocol.md).
struct PairCode: Equatable {
    var name: String
    /// "https://address[:port]", to be tried in this order.
    var addresses: [String]
    var spki: String
    var code: String
    var until: Date?
}

enum PairFailure: LocalizedError, Equatable {
    case notACode
    case otherApp(String)
    case newer
    case incomplete
    case expired
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .notACode: String(localized: "This is not a keelView pairing code.")
        case .otherApp(let app): String(localized: "This is a pairing code for \(app). Scan it with \(app).")
        case .newer: String(localized: "This code is for a newer keelView. Please update the app.")
        case .incomplete: String(localized: "The pairing code is incomplete. Make a new one on the NAS's page.")
        case .expired: String(localized: "The pairing code is too old. Make a new one on the NAS's page.")
        case .unreachable(let why):
            String(localized: "The NAS could not be reached. Is this device on the same network? (\(why))")
        }
    }
}

enum Pairing {
    /// Reads the text of a scanned code: one line of JSON with "keelview-pair": 1.
    static func parse(_ text: String, now: Date = Date()) throws -> PairCode {
        guard let data = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw PairFailure.notACode }
        guard let version = object["keelview-pair"] as? Int else {
            if object["keelmgr-pair"] != nil { throw PairFailure.otherApp("keelMGR") }
            if object["krdp-pair"] != nil { throw PairFailure.otherApp("kRDPclient") }
            throw PairFailure.notACode
        }
        guard version == 1 else { throw PairFailure.newer }
        let addresses = (object["addresses"] as? [String] ?? []).filter { $0.lowercased().hasPrefix("https://") }
        let spki = (object["spki"] as? String ?? "").lowercased()
        guard !addresses.isEmpty, spki.count == 64, spki.allSatisfy(\.isHexDigit),
              let code = object["code"] as? String, !code.isEmpty
        else { throw PairFailure.incomplete }
        let until = (object["until"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        if let until, until < now { throw PairFailure.expired }
        return PairCode(name: object["name"] as? String ?? "", addresses: addresses, spki: spki, code: code, until: until)
    }

    /// Hands the code in at the first address that answers and keeps what comes back.
    @MainActor static func connect(_ code: PairCode) async throws -> Connection {
        let device = UIDevice.current.name
        var last = ""
        for address in code.addresses {
            do {
                let got = try await KeelSource.pair(url: address, spki: code.spki, code: code.code, deviceName: device)
                var conn = Connection()
                conn.kind = .keel
                conn.url = address
                conn.spki = code.spki
                conn.token = got.token
                conn.device = got.device
                conn.name = got.name.isEmpty ? code.name : got.name
                return conn
            } catch let failure as KeelFailure {
                throw failure  // the NAS answered: the other addresses are the same NAS
            } catch {
                last = error.localizedDescription
            }
        }
        throw PairFailure.unreachable(last)
    }
}
