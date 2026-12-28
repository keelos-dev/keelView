import Foundation

/// One photo on the share. `path` is relative to the share's root, without a leading slash.
struct Photo: Codable, Hashable, Sendable, Identifiable {
    let path: String
    let size: Int64
    let mtime: Double

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var date: Date { Date(timeIntervalSince1970: mtime) }
}

/// One directory: its sub-directories (full paths from the share's root) and its photos.
struct Listing: Sendable {
    var dirs: [String] = []
    var photos: [Photo] = []
}

/// Where the photos are. Equal values mean the same place with the same account.
struct Connection: Equatable, Sendable {
    enum Kind: String, Sendable {
        /// A keelNAS paired by its code: its photo service over HTTPS (docs/protocol.md).
        case keel
        /// Any NAS: a shared folder over SMB, typed in by hand.
        case smb
    }

    var kind = Kind.smb

    // SMB
    var host = ""
    var share = ""
    var folder = ""
    var user = ""
    var password = ""

    // keelNAS
    /// "https://address[:port]"
    var url = ""
    /// SHA-256 of the server certificate's public key, lowercase hex: the only certificate accepted.
    var spki = ""
    /// This device's token, given at pairing.
    var token = ""
    /// This device's id on the NAS.
    var device = ""
    /// What the NAS calls the paired folder.
    var name = ""

    var isComplete: Bool {
        switch kind {
        case .keel: !url.isEmpty && !token.isEmpty
        case .smb: !host.isEmpty && !share.isEmpty
        }
    }

    /// The top folder as a path the source understands ("" is the share's root, or the paired folder).
    var root: String {
        kind == .smb ? folder.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ ")) : ""
    }

    /// Names what is cached for this place (no password or token in it).
    var cacheName: String {
        switch kind {
        case .keel: "keel:\(spki):\(device)"
        case .smb: "\(user)@\(host)/\(share)/\(root)"
        }
    }
}

/// Something photos are read from.
protocol PhotoSource: Sendable {
    /// The sub-directories and photos of `dir`, sorted by name.
    func list(_ dir: String) async throws -> Listing
    /// Every photo below the top folder, when the source can say so in one answer; nil: walk the folders.
    func all() async throws -> [Photo]?
    /// The whole file.
    func read(_ path: String) async throws -> Data
    /// The photo made smaller by the source, at most about `pixels` on its long side; nil: read the whole file.
    func sized(_ path: String, pixels: Int) async throws -> Data?
    func close() async
}

extension Connection {
    /// One source for looking around and viewing, one for walking the whole folder, some for thumbnails.
    func makeSources() -> (front: any PhotoSource, scanner: any PhotoSource, thumbs: [any PhotoSource]) {
        switch kind {
        case .keel:
            let one = KeelSource(self)  // HTTP: one client serves everything at once
            return (one, one, [one])
        case .smb:
            return (SMBSession(self), SMBSession(self), [SMBSession(self), SMBSession(self)])
        }
    }
}

enum PhotoFiles {
    static let extensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "gif", "webp", "tif", "tiff", "bmp"]

    static func isPhoto(_ name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }
        return extensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Directories that hold no photos of the user's: hidden ones, snapshot and sync bookkeeping, recycle bins.
    static func isSkippedDirectory(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("@") || name.hasPrefix("#") || name.hasPrefix("$")
    }

    static func join(_ dir: String, _ name: String) -> String {
        dir.isEmpty ? name : dir + "/" + name
    }
}
