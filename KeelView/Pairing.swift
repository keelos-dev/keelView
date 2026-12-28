import Foundation
import UIKit

/// What the pairing code on the keelNAS page says (docs/protocol.md): where the NAS is and how to know it is
/// the right one. Nothing in it is secret; the NAS decides who gets in when a device asks.
struct PairCode: Equatable {
    var name: String
    /// "https://address[:port]", to be tried in this order.
    var addresses: [String]
    var spki: String
}

/// A device that has asked and waits to be accepted on the NAS's page.
struct PendingPair: Equatable {
    var conn: Connection
    /// Shown here and on the NAS's page.
    var check: String
}

enum PairFailure: LocalizedError, Equatable {
    case notACode
    case otherApp(String)
    case newer
    case incomplete
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .notACode: String(localized: "This is not a keelView pairing code.")
        case .otherApp(let app): String(localized: "This is a pairing code for \(app). Scan it with \(app).")
        case .newer: String(localized: "This code is for a newer keelView. Please update the app.")
        case .incomplete: String(localized: "The pairing code is incomplete.")
        case .unreachable(let why):
            String(localized: "The NAS could not be reached. Is this device on the same network? (\(why))")
        }
    }
}

enum Pairing {
    /// Reads the text of a scanned code: one line of JSON with "keelview-pair": 1.
    static func parse(_ text: String) throws -> PairCode {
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
        guard !addresses.isEmpty, spki.count == 64, spki.allSatisfy(\.isHexDigit) else { throw PairFailure.incomplete }
        return PairCode(name: object["name"] as? String ?? "", addresses: addresses, spki: spki)
    }

    /// Asks at the first address that answers.
    @MainActor static func ask(_ code: PairCode) async throws -> PendingPair {
        let device = UIDevice.current.name
        var last = ""
        for address in code.addresses {
            do {
                let got = try await KeelSource.ask(url: address, spki: code.spki, deviceName: device)
                var conn = Connection()
                conn.kind = .keel
                conn.url = address
                conn.spki = code.spki
                conn.token = got.token
                conn.device = got.device
                conn.name = code.name
                return PendingPair(conn: conn, check: got.check)
            } catch let failure as KeelFailure {
                throw failure  // the NAS answered: the other addresses are the same NAS
            } catch {
                last = error.localizedDescription
            }
        }
        throw PairFailure.unreachable(last)
    }

    /// Waits until the device is accepted on the NAS's page (or turned down: `KeelFailure.refused`).
    /// Ends with `CancellationError` when the task is cancelled.
    static func wait(_ pending: PendingPair, every: Duration = .seconds(2)) async throws -> Connection {
        var misses = 0
        while true {
            try await Task.sleep(for: every)
            do {
                let conn = pending.conn
                if let name = try await KeelSource.accepted(url: conn.url, spki: conn.spki, token: conn.token) {
                    var done = conn
                    if !name.isEmpty { done.name = name }
                    return done
                }
                misses = 0
            } catch KeelFailure.removed {
                throw KeelFailure.refused
            } catch let failure as KeelFailure {
                throw failure
            } catch {
                // The network hiccuped: a few of those are fine.
                try Task.checkCancellation()
                misses += 1
                if misses > 10 { throw PairFailure.unreachable(error.localizedDescription) }
            }
        }
    }
}
