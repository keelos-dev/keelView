import CryptoKit
import Foundation
import Observation
import UIKit

/// The photos of the chosen folder: directory listings for browsing, the list of all photos for the slideshow.
@MainActor @Observable
final class Library {
    enum Scan: Equatable {
        case idle
        case running(found: Int)
        case failed(String)
    }

    private(set) var connection = Connection()
    private(set) var listings: [String: Listing] = [:]
    private(set) var listErrors: [String: String] = [:]
    /// Every photo below the folder, sorted by path.
    private(set) var all: [Photo] = []
    private(set) var scan: Scan = .idle
    private(set) var lastScan: Date?
    let playlist = Playlist()

    @ObservationIgnored private(set) var images: ImageStore?
    @ObservationIgnored private var front: (any PhotoSource)?
    @ObservationIgnored private var scanner: (any PhotoSource)?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var shuffle = true

    var root: String { connection.root }

    /// Points the library at a place. The list saved from the last run is used until the new scan is done.
    func configure(_ conn: Connection, shuffle: Bool) {
        self.shuffle = shuffle
        guard conn != connection else {
            playlist.update(library: all, shuffle: shuffle)
            return
        }
        scanTask?.cancel()
        connection = conn
        listings = [:]
        listErrors = [:]
        all = []
        scan = .idle
        lastScan = nil
        images = nil
        front = nil
        scanner = nil
        playlist.update(library: [], shuffle: shuffle)
        guard conn.isComplete else { return }

        let sources = conn.makeSources()
        front = sources.front
        scanner = sources.scanner
        let screen = UIScreen.main
        let pixels = Int(max(screen.bounds.width, screen.bounds.height) * screen.scale)
        images = ImageStore(
            conn: conn, full: sources.front, thumbs: sources.thumbs, screenPixels: min(pixels, 3000))

        if let saved = try? Data(contentsOf: indexFile(conn)),
           let photos = try? JSONDecoder().decode([Photo].self, from: saved) {
            all = photos
            playlist.update(library: photos, shuffle: shuffle)
        }
        rescan()
    }

    /// Reads one directory for the browser.
    func load(_ dir: String, force: Bool = false) async {
        guard let front, force || listings[dir] == nil else { return }
        let conn = connection
        do {
            let listing = try await front.list(dir)
            guard conn == connection else { return }
            listings[dir] = listing
            listErrors[dir] = nil
        } catch {
            guard conn == connection else { return }
            listErrors[dir] = error.localizedDescription
        }
    }

    /// Walks the whole folder again; the slideshow's coming photos follow the result.
    func rescan() {
        guard let scanner, connection.isComplete else { return }
        if case .running = scan { return }
        let conn = connection
        scan = .running(found: 0)
        scanTask = Task {
            var found: [Photo] = []
            var queue = [conn.root]
            do {
                if let everything = try await scanner.all() {
                    found = everything
                    queue = []
                }
                while !queue.isEmpty {
                    let dir = queue.removeFirst()
                    let listing: Listing
                    do {
                        listing = try await scanner.list(dir)
                    } catch let e as POSIXError where dir != conn.root && [.ENOENT, .EACCES, .ENOTDIR].contains(e.code) {
                        continue  // a folder that went away or is closed to this user
                    }
                    try Task.checkCancellation()
                    found.append(contentsOf: listing.photos)
                    queue.append(contentsOf: listing.dirs)
                    scan = .running(found: found.count)
                    // A first walk of a big folder takes minutes: the slideshow may start with what is there so far.
                    if all.isEmpty, found.count >= max(20, 2 * playlist.count) {
                        playlist.update(library: found, shuffle: shuffle)
                    }
                }
            } catch {
                if conn == connection, !Task.isCancelled { scan = .failed(error.localizedDescription) }
                return
            }
            guard conn == connection, !Task.isCancelled else { return }
            found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            if found != all {
                // What the browser has open follows too.
                let open = Array(listings.keys)
                Task { for dir in open { await load(dir, force: true) } }
                all = found
                playlist.update(library: found, shuffle: shuffle)
                if let data = try? JSONEncoder().encode(found) {
                    let file = indexFile(conn)
                    try? FileManager.default.createDirectory(
                        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                }
            }
            lastScan = Date()
            scan = .idle
        }
    }

    private func indexFile(_ conn: Connection) -> URL {
        let name = SHA256.hash(data: Data(conn.cacheName.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "index-\(name).json")
    }
}
