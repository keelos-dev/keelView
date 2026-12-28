import AMSMB2
import Foundation
import os

enum SMBFailure: LocalizedError {
    case badAddress

    var errorDescription: String? {
        switch self {
        case .badAddress: String(localized: "The server address is not valid.")
        }
    }
}

/// One SMB connection to the share. Requests run one after another; a dropped connection is made again once.
actor SMBSession: PhotoSource {
    private let conn: Connection
    private var manager: SMB2Manager?
    private var tail: Task<Void, Never>?

    private let timeout: TimeInterval

    init(_ conn: Connection, timeout: TimeInterval = 20) {
        self.conn = conn
        self.timeout = timeout
    }

    /// The sub-directories and photos of `dir`, sorted by name.
    func list(_ dir: String) async throws -> Listing {
        try await serial { manager in
            let items: [[URLResourceKey: any Sendable]] = try await withCheckedThrowingContinuation { c in
                manager.contentsOfDirectory(atPath: dir.isEmpty ? "/" : dir, recursive: false) { c.resume(with: $0) }
            }
            var out = Listing()
            for item in items {
                guard let name = item[.nameKey] as? String else { continue }
                let isDir = (item[.isDirectoryKey] as? NSNumber)?.boolValue ?? false
                if isDir {
                    if !PhotoFiles.isSkippedDirectory(name) { out.dirs.append(PhotoFiles.join(dir, name)) }
                } else if PhotoFiles.isPhoto(name) {
                    let size = (item[.fileSizeKey] as? NSNumber)?.int64Value ?? 0
                    let mtime = (item[.contentModificationDateKey] as? Date)?.timeIntervalSince1970 ?? 0
                    if size > 0 {
                        out.photos.append(Photo(path: PhotoFiles.join(dir, name), size: size, mtime: mtime.rounded()))
                    }
                }
            }
            out.dirs.sort { $0.localizedStandardCompare($1) == .orderedAscending }
            out.photos.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            return out
        }
    }

    /// The whole file. Cancelling the calling task stops the transfer.
    func read(_ path: String) async throws -> Data {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await serial { manager in
                try await manager.contents(atPath: path, range: Range<UInt64>?.none) { _, _ in
                    !cancelled.withLock { $0 }
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    func all() async throws -> [Photo]? { nil }

    func sized(_ path: String, pixels: Int) async throws -> Data? { nil }

    func close() async {
        let old = manager
        manager = nil
        try? await old?.disconnectShare()
    }

    private func connected() async throws -> SMB2Manager {
        if let manager { return manager }
        // "name", "address" or "address:port".
        let parts = URLComponents(string: "smb://" + conn.host.trimmingCharacters(in: .whitespaces))
        let credential = conn.user.isEmpty
            ? nil : URLCredential(user: conn.user, password: conn.password, persistence: .forSession)
        guard let url = parts?.url, let made = SMB2Manager(url: url, credential: credential) else {
            throw SMBFailure.badAddress
        }
        made.timeout = timeout
        try await made.connectShare(name: conn.share)
        manager = made
        return made
    }

    private func serial<T: Sendable>(_ op: @escaping @Sendable (SMB2Manager) async throws -> T) async throws -> T {
        let before = tail
        let task = Task { () throws -> T in
            await before?.value
            try Task.checkCancellation()
            return try await self.attempt(op)
        }
        tail = Task { _ = try? await task.value }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func attempt<T: Sendable>(_ op: @Sendable (SMB2Manager) async throws -> T) async throws -> T {
        do {
            return try await op(try await connected())
        } catch {
            if Task.isCancelled { throw CancellationError() }
            // The answer came from the server: asking again gives the same.
            if let e = error as? POSIXError, [.ENOENT, .ENOTDIR, .EACCES, .EPERM, .ECANCELED].contains(e.code) {
                throw error
            }
            // Otherwise the connection may have been dropped while idle: once more on a new one.
            manager = nil
            return try await op(try await connected())
        }
    }
}
