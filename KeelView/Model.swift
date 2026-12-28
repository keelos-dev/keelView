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
    var host = ""
    var share = ""
    var folder = ""
    var user = ""
    var password = ""

    var isComplete: Bool { !host.isEmpty && !share.isEmpty }

    /// The folder as a path inside the share ("" is the share's root).
    var root: String { folder.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ ")) }

    /// Names what is cached for this place (the password is not part of it).
    var cacheName: String { "\(user)@\(host)/\(share)/\(root)" }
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
