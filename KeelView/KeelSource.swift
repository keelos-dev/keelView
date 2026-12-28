import CryptoKit
import Foundation
import os

enum KeelFailure: LocalizedError, Equatable {
    case removed
    case badCode
    case server(Int, String)
    case badAnswer

    var errorDescription: String? {
        switch self {
        case .removed: String(localized: "This device was removed on the NAS. Scan a new pairing code.")
        case .badCode: String(localized: "The pairing code was already used or is too old. Make a new one on the NAS's page.")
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
        let (data, response) = try await session.data(for: request)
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
        if problem?.error == "bad_code" { return .badCode }
        return .server(status, problem?.message ?? problem?.error ?? "")
    }

    /// Trades a pairing code for this device's token.
    static func pair(url: String, spki: String, code: String, deviceName: String) async throws -> (token: String, device: String, name: String) {
        struct Answer: Decodable {
            var token: String
            var device: String?
            var name: String?
        }
        let base = url.hasSuffix("/") ? String(url.dropLast()) : url
        guard let target = URL(string: base + "/view/v1/pair") else { throw SMBFailure.badAddress }
        var request = URLRequest(url: target, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["code": code, "name": deviceName])
        let session = makeSession(spki: spki)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw failure(status, data) }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), !answer.token.isEmpty else {
            throw KeelFailure.badAnswer
        }
        return (answer.token, answer.device ?? "", answer.name ?? "")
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
