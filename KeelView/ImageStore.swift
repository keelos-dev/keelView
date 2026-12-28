import CryptoKit
import ImageIO
import UIKit

/// Loads photos from the share: small ones for the grid (kept on disk), screen-sized ones for viewing (a few in memory).
actor ImageStore {
    static let thumbPixels = 400

    private let prefix: String
    private let full: any PhotoSource
    private let thumbs: [any PhotoSource]
    private var turn = 0
    private let screenPixels: Int
    private let thumbDir: URL

    private nonisolated(unsafe) let thumbCache = NSCache<NSString, UIImage>()
    private nonisolated(unsafe) let screenCache = NSCache<NSString, UIImage>()

    init(conn: Connection, full: any PhotoSource, thumbs: [any PhotoSource], screenPixels: Int) {
        self.prefix = conn.cacheName
        self.full = full
        self.thumbs = thumbs
        self.screenPixels = screenPixels
        self.thumbDir = Self.thumbRoot
        try? FileManager.default.createDirectory(at: thumbDir, withIntermediateDirectories: true)
        thumbCache.countLimit = 600
        screenCache.countLimit = 6
    }

    static var thumbRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "thumbs")
    }

    static func clearThumbs() {
        try? FileManager.default.removeItem(at: thumbRoot)
    }

    nonisolated func cachedThumb(_ photo: Photo) -> UIImage? {
        thumbCache.object(forKey: key(photo) as NSString)
    }

    nonisolated func cachedScreen(_ photo: Photo) -> UIImage? {
        screenCache.object(forKey: key(photo) as NSString)
    }

    func thumb(_ photo: Photo) async -> UIImage? {
        let k = key(photo)
        if let hit = thumbCache.object(forKey: k as NSString) { return hit }
        let file = thumbDir.appending(path: k + ".jpg")
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            thumbCache.setObject(image, forKey: k as NSString)
            return image
        }
        turn += 1
        guard let image = await fetch(photo, from: thumbs[turn % thumbs.count], pixels: Self.thumbPixels)
        else { return nil }
        thumbCache.setObject(image, forKey: k as NSString)
        if let jpeg = image.jpegData(compressionQuality: 0.8) {
            try? FileManager.default.createDirectory(at: thumbDir, withIntermediateDirectories: true)
            try? jpeg.write(to: file, options: .atomic)
        }
        return image
    }

    func screen(_ photo: Photo) async -> UIImage? {
        let k = key(photo)
        if let hit = screenCache.object(forKey: k as NSString) { return hit }
        guard let image = await fetch(photo, from: full, pixels: screenPixels) else { return nil }
        screenCache.setObject(image, forKey: k as NSString)
        return image
    }

    /// The source's own smaller version when it makes one, else the whole file made smaller here.
    private func fetch(_ photo: Photo, from source: any PhotoSource, pixels: Int) async -> UIImage? {
        if let small = (try? await source.sized(photo.path, pixels: pixels)) ?? nil,
           let image = Self.decode(small, maxPixel: pixels) {
            return image
        }
        guard !Task.isCancelled, let data = try? await source.read(photo.path) else { return nil }
        return Self.decode(data, maxPixel: pixels)
    }

    private nonisolated func key(_ photo: Photo) -> String {
        let text = "\(prefix)|\(photo.path)|\(photo.size)|\(Int64(photo.mtime))"
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Decodes at most `maxPixel` on the long side, turned the way the camera held it.
    private static func decode(_ data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
