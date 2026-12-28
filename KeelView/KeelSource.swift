import CryptoKit
import Foundation
import os

enum KeelFailure: LocalizedError, Equatable {
    case removed
    case refused
    case waiting
    case busy
    case noAnswer(String)
    case server(Int, String)
    case badAnswer

    var errorDescription: String? {
        switch self {
        case .removed: String(localized: "This device was removed on the NAS. Scan the code on its page to ask again.")
        case .refused: String(localized: "The NAS did not accept this device. Scan the code again to ask once more.")
        case .waiting: String(localized: "This device has not been accepted on the NAS yet.")
        case .busy: String(localized: "Too many devices are waiting to be accepted on the NAS. Try again in a few minutes.")
        case .noAnswer(let host):
            String(localized: "The NAS does not answer at \(host). If its address has changed, scan the code on its page again.")
        case .server(let status, let message): message.isEmpty ? "HTTP \(status)" : message
        case .badAnswer: String(localized: "The NAS gave an answer keelView does not understand.")
        }
    }
}

/// keelNAS's photo service (docs/protocol.md): HTTPS with the certificate named in the pairing code, a token per device.
final class KeelSource: PhotoSource {
    private let base: String
    private let token: String
    private let session: URLSession
    /// Set once the service says it does not make smaller versions, or cannot list everything at once.
    private let lacks = OSAllocatedUnfairLock(initialState: (sized: false, all: false))

    init(_ conn: Connection) {
        base = conn.url.hasSuffix("/") ? String(conn.url.dropLast()) : conn.url
        token = conn.token
        session = Self.makeSession(spki: conn.spki)
    }

    static func makeSession(spki: String) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpMaximumConnectionsPerHost = 4
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: PinnedServer(spki: spki), delegateQueue: nil)
    }

    func list(_ dir: String) async throws -> Listing {
        struct Answer: Decodable {
            struct Item: Decodable {
                var name: String
                var size: Int64
                var mtime: Double
            }
            var dirs: [String]
            var photos: [Item]
        }
        let (data, _) = try await get("list", ["path": dir])
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw KeelFailure.badAnswer }
        var out = Listing()
        out.dirs = answer.dirs.filter { !PhotoFiles.isSkippedDirectory($0) }.map { PhotoFiles.join(dir, $0) }
        out.photos = answer.photos.filter { PhotoFiles.isPhoto($0.name) && $0.size > 0 }
            .map { Photo(path: PhotoFiles.join(dir, $0.name), size: $0.size, mtime: $0.mtime.rounded()) }
        out.dirs.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        out.photos.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return out
    }

    func all() async throws -> [Photo]? {
        struct Answer: Decodable {
            struct Item: Decodable {
                var path: String
                var size: Int64
                var mtime: Double
            }
            var photos: [Item]
        }
        if lacks.withLock({ $0.all }) { return nil }
        let (data, status) = try await get("all", [:], maybe: [501])
        if status == 501 {
            lacks.withLock { $0.all = true }
            return nil
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw KeelFailure.badAnswer }
        return answer.photos.filter { PhotoFiles.isPhoto(($0.path as NSString).lastPathComponent) && $0.size > 0 }
            .map { Photo(path: $0.path, size: $0.size, mtime: $0.mtime.rounded()) }
    }

    func read(_ path: String) async throws -> Data {
        try await get("file", ["path": path]).0
    }

    func sized(_ path: String, pixels: Int) async throws -> Data? {
        if lacks.withLock({ $0.sized }) { return nil }
        // 501: the service makes no smaller versions at all. 415: not of this photo.
        let (data, status) = try await get("thumb", ["path": path, "size": String(pixels)], maybe: [501, 415])
        if status == 501 { lacks.withLock { $0.sized = true } }
        return status == 200 ? data : nil
    }

    func close() async {
        session.invalidateAndCancel()
    }

    private func get(_ what: String, _ query: [String: String], maybe: Set<Int> = []) async throws -> (Data, Int) {
        guard var parts = URLComponents(string: base + "/view/v1/" + what) else { throw SMBFailure.badAddress }
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        // "+" in a file name must not arrive as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw SMBFailure.badAddress }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where [.cannotConnectToHost, .timedOut, .cannotFindHost, .networkConnectionLost].contains(error.code) {
            throw KeelFailure.noAnswer(url.host() ?? base)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 || maybe.contains(status) { return (data, status) }
        throw Self.failure(status, data)
    }

    static func failure(_ status: Int, _ body: Data) -> KeelFailure {
        struct Problem: Decodable {
            var error: String?
            var message: String?
        }
        let problem = try? JSONDecoder().decode(Problem.self, from: body)
        if status == 401 { return .removed }
        if problem?.error == "waiting" { return .waiting }
        if status == 429 { return .busy }
        return .server(status, problem?.message ?? problem?.error ?? "")
    }

    /// Asks the NAS to let this device in. The token that comes back is of no use until someone accepts
    /// the device on the NAS's page; `check` is the number shown on both sides so they accept the right one.
    static func ask(url: String, spki: String, deviceName: String) async throws -> (token: String, device: String, check: String) {
        struct Answer: Decodable {
            var token: String
            var device: String?
            var check: String?
        }
        var request = URLRequest(url: try pairURL(url), timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["name": deviceName])
        let data = try await send(request, spki: spki)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), !answer.token.isEmpty else {
            throw KeelFailure.badAnswer
        }
        return (answer.token, answer.device ?? "", answer.check ?? "")
    }

    /// Whether the device was accepted yet: nil while it waits, else the name of the folder it was given.
    /// A device that was turned down (or waited too long) gets `KeelFailure.removed`.
    static func accepted(url: String, spki: String, token: String) async throws -> String? {
        struct Answer: Decodable {
            var state: String
            var name: String?
        }
        var request = URLRequest(url: try pairURL(url), timeoutInterval: 8)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let data = try await send(request, spki: spki)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw KeelFailure.badAnswer }
        return answer.state == "paired" ? (answer.name ?? "") : nil
    }

    private static func pairURL(_ url: String) throws -> URL {
        let base = url.hasSuffix("/") ? String(url.dropLast()) : url
        guard let target = URL(string: base + "/view/v1/pair") else { throw SMBFailure.badAddress }
        return target
    }

    private static func send(_ request: URLRequest, spki: String) async throws -> Data {
        let session = makeSession(spki: spki)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw failure(status, data) }
        return data
    }
}

/// Accepts exactly the server whose public key the pairing code named, whatever its certificate otherwise says.
private final class PinnedServer: NSObject, URLSessionDelegate, Sendable {
    private let spki: String

    init(spki: String) {
        self.spki = spki.lowercased().filter(\.isHexDigit)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
    {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else { return (.performDefaultHandling, nil) }
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
              let key = DER.subjectPublicKeyInfo(ofCertificate: SecCertificateCopyData(leaf) as Data),
              SHA256.hash(data: key).map({ String(format: "%02x", $0) }).joined() == spki
        else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}

/// Just enough DER to cut the SubjectPublicKeyInfo out of an X.509 certificate, for any key type.
enum DER {
    /// The element starting at `at`: its tag, its whole extent and its content's.
    private static func element(_ d: Data, at: Int) -> (tag: UInt8, whole: Range<Int>, content: Range<Int>)? {
        guard at + 2 <= d.count else { return nil }
        let tag = d[at]
        var len = Int(d[at + 1])
        var p = at + 2
        if len & 0x80 != 0 {
            let n = len & 0x7F
            guard n >= 1, n <= 4, p + n <= d.count else { return nil }
            len = 0
            for i in 0..<n { len = len << 8 | Int(d[p + i]) }
            p += n
        }
        guard p + len <= d.count else { return nil }
        return (tag, at..<(p + len), p..<(p + len))
    }

    /// Certificate ::= SEQUENCE { tbsCertificate SEQUENCE { [0] version?, serial, signature, issuer, validity,
    /// subject, subjectPublicKeyInfo, … }, … }
    static func subjectPublicKeyInfo(ofCertificate der: Data) -> Data? {
        let d = Data(der)  // indices from 0
        guard let cert = element(d, at: 0), cert.tag == 0x30,
              let tbs = element(d, at: cert.content.lowerBound), tbs.tag == 0x30
        else { return nil }
        var p = tbs.content.lowerBound
        var fields: [Range<Int>] = []
        while p < tbs.content.upperBound, fields.count < 8 {
            guard let e = element(d, at: p) else { return nil }
            if !(fields.isEmpty && e.tag == 0xA0) { fields.append(e.whole) }  // the explicit version is not counted
            p = e.whole.upperBound
        }
        guard fields.count >= 6 else { return nil }
        return d.subdata(in: fields[5])
    }
}
