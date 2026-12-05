import Foundation
import AppKit
import CryptoKit
import ImageIO

struct PersistedStore: Codable {
    var items: [ClipboardItem]
    var pinboards: [Pinboard]
    var settings: AppSettings

    init(items: [ClipboardItem], pinboards: [Pinboard], settings: AppSettings) {
        self.items = items
        self.pinboards = pinboards
        self.settings = settings
    }

    /// Lenient decoding: one unreadable item or pinboard is skipped instead of discarding the whole store.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decode([Lossy<ClipboardItem>].self, forKey: .items))?.compactMap(\.value) ?? []
        pinboards = (try? c.decode([Lossy<Pinboard>].self, forKey: .pinboards))?.compactMap(\.value) ?? []
        settings = (try? c.decodeIfPresent(AppSettings.self, forKey: .settings)) ?? AppSettings()
    }
}

private enum StoreLoadIssue: Error {
    case skippedEntries(items: Int, pinboards: Int)
}

/// Decodes a value if possible, otherwise yields nil without failing the surrounding array.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

final class StorageManager {
    static let shared = StorageManager()

    let baseDirectory: URL
    let assetsDirectory: URL
    let storeFileURL: URL

    private let imageCache = NSCache<NSString, NSImage>()
    private let thumbCache = NSCache<NSString, NSImage>()
    private let appIconCache = NSCache<NSString, NSImage>()
    private let appColorCache = NSCache<NSString, NSString>()
    private let saveQueue = DispatchQueue(label: "com.pasteflow.storage", qos: .utility)

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        baseDirectory = appSupport.appendingPathComponent("PasteFlow", isDirectory: true)
        assetsDirectory = baseDirectory.appendingPathComponent("assets", isDirectory: true)
        storeFileURL = baseDirectory.appendingPathComponent("store.json")

        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: assetsDirectory, withIntermediateDirectories: true)
        imageCache.countLimit = 120
    }

    // MARK: - Load & Save

    func loadStore() -> PersistedStore {
        guard FileManager.default.fileExists(atPath: storeFileURL.path),
              let data = try? Data(contentsOf: storeFileURL) else {
            return makeDefaultStore()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let store = try decoder.decode(PersistedStore.self, from: data)
            // If some entries had to be skipped, keep the original file so nothing is silently lost.
            if let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let rawItems = (raw["items"] as? [Any])?.count ?? 0
                let rawBoards = (raw["pinboards"] as? [Any])?.count ?? 0
                if store.items.count < rawItems || store.pinboards.count < rawBoards {
                    backUpUnreadableStore(reason: StoreLoadIssue.skippedEntries(
                        items: rawItems - store.items.count,
                        pinboards: rawBoards - store.pinboards.count
                    ))
                }
            }
            return store
        } catch {
            // Never let the next save overwrite data we could not read: keep a copy next to the store first.
            backUpUnreadableStore(reason: error)
            return makeDefaultStore()
        }
    }

    private func backUpUnreadableStore(reason: Error) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backupURL = baseDirectory.appendingPathComponent("store.broken-\(formatter.string(from: Date())).json")
        do {
            try FileManager.default.copyItem(at: storeFileURL, to: backupURL)
            NSLog("PasteFlow: could not read store.json (%@). Backed it up to %@", String(describing: reason), backupURL.path)
        } catch {
            NSLog("PasteFlow: could not read store.json (%@) and backup failed: %@", String(describing: reason), String(describing: error))
        }
    }

    /// Blocks until every queued save has been written (used when the app quits).
    func flushPendingSaves() {
        saveQueue.sync {}
    }

    func saveStore(_ store: PersistedStore) {
        saveQueue.async { [storeFileURL] in
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted]
            if let data = try? encoder.encode(store) {
                try? data.write(to: storeFileURL, options: .atomic)
            }
        }
    }

    private func makeDefaultStore() -> PersistedStore {
        let favoritesBoard = Pinboard(name: "Favorites", color: .orange)
        let snippetsBoard = Pinboard(name: "Snippets", color: .blue)
        let welcomeItem = ClipboardItem(
            type: .text,
            customTitle: "Welcome to PasteFlow",
            text: "Press ⇧⌘V anytime to open PasteFlow.\n\n• Start typing to search instantly\n• Press ⌘1–⌘9 for Quick Paste\n• Press Space to preview or edit\n• Drag cards onto Pinboards to keep them forever\n• Press ⇧⌘C to open Paste Stack",
            sourceAppName: "PasteFlow",
            sourceAppBundleID: "com.pasteflow.app",
            headerColorHex: "#4A90E2",
            pinboardIDs: [favoritesBoard.id],
            inHistory: true,
            contentHash: sha256("welcome-pasteflow")
        )
        let colorSample = ClipboardItem(
            type: .color,
            text: "#4A90E2",
            colorHex: "#4A90E2",
            sourceAppName: "PasteFlow",
            sourceAppBundleID: "com.pasteflow.app",
            headerColorHex: "#4A90E2",
            pinboardIDs: [snippetsBoard.id],
            inHistory: true,
            contentHash: sha256("#4A90E2")
        )
        return PersistedStore(
            items: [welcomeItem, colorSample],
            pinboards: [favoritesBoard, snippetsBoard],
            settings: AppSettings()
        )
    }

    // MARK: - Images

    func saveImage(_ image: NSImage, preferredPNGData: Data? = nil) -> (fileName: String, width: Int, height: Int, byteSize: Int, hash: String)? {
        let pngData: Data?
        if let preferredPNGData {
            pngData = preferredPNGData
        } else if let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff) {
            pngData = rep.representation(using: .png, properties: [:])
        } else {
            pngData = nil
        }

        guard let data = pngData, !data.isEmpty else { return nil }
        let hash = sha256(data)
        let fileName = "\(hash.prefix(24)).png"
        let fileURL = assetsDirectory.appendingPathComponent(fileName)

        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? data.write(to: fileURL, options: .atomic)
        }

        var width = Int(image.size.width)
        var height = Int(image.size.height)
        if let rep = NSBitmapImageRep(data: data) {
            width = rep.pixelsWide
            height = rep.pixelsHigh
        }

        imageCache.setObject(image, forKey: fileName as NSString)
        return (fileName, width, height, data.count, hash)
    }

    func loadImage(fileName: String) -> NSImage? {
        if let cached = imageCache.object(forKey: fileName as NSString) {
            return cached
        }
        let url = assetsDirectory.appendingPathComponent(fileName)
        guard let img = NSImage(contentsOf: url) else { return nil }
        imageCache.setObject(img, forKey: fileName as NSString)
        return img
    }

    /// Returns a fast pre-downscaled Retina thumbnail (max 480px) for smooth 120fps card strip rendering.
    /// Full-resolution original is still used by Preview, Editor, and PasteEngine.
    func loadThumbnail(fileName: String, maxPixelSize: CGFloat = 480) -> NSImage? {
        if let cached = thumbCache.object(forKey: fileName as NSString) {
            return cached
        }
        let url = assetsDirectory.appendingPathComponent(fileName)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return loadImage(fileName: fileName)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgThumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
            let thumb = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
            thumbCache.setObject(thumb, forKey: fileName as NSString)
            return thumb
        }
        return loadImage(fileName: fileName)
    }

    func overwriteImage(_ image: NSImage, fileName: String) -> (width: Int, height: Int, byteSize: Int)? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else {
            return nil
        }
        let url = assetsDirectory.appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
        imageCache.setObject(image, forKey: fileName as NSString)
        return (rep.pixelsWide, rep.pixelsHigh, data.count)
    }

    func deleteAssetIfUnused(fileName: String?, remainingItems: [ClipboardItem]) {
        guard let fileName else { return }
        let stillUsed = remainingItems.contains {
            $0.imageFileName == fileName || $0.linkMetadata?.previewImageFileName == fileName
        }
        if !stillUsed {
            let url = assetsDirectory.appendingPathComponent(fileName)
            try? FileManager.default.removeItem(at: url)
            imageCache.removeObject(forKey: fileName as NSString)
            thumbCache.removeObject(forKey: fileName as NSString)
        }
    }

    // MARK: - App Icons & Dominant Colors

    /// Renders a macOS workspace icon at crisp high resolution (256x256) and optionally trims
    /// built-in macOS icon transparent padding so it bleeds flush to the card header edges just like Paste.app.
    private func renderHighResIcon(_ rawIcon: NSImage, pixelSize: Int = 256, trimTransparentPadding: Bool = false) -> NSImage {
        let targetSize = NSSize(width: pixelSize, height: pixelSize)
        let copy = (rawIcon.copy() as? NSImage) ?? rawIcon
        copy.size = targetSize

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return copy
        }
        rep.size = targetSize

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            ctx.imageInterpolation = .high
            NSGraphicsContext.current = ctx
            copy.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()

        if trimTransparentPadding, let cg = rep.cgImage {
            // Find opaque bounding box (alpha > 20) to eliminate the ~10% transparent margin baked into macOS .icns files
            var minX = pixelSize, maxX = 0, minY = pixelSize, maxY = 0
            for y in stride(from: 0, to: pixelSize, by: 2) {
                for x in stride(from: 0, to: pixelSize, by: 2) {
                    if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.12 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
            if maxX > minX + 32 && maxY > minY + 32 {
                // Keep a clean square crop centered on the opaque icon artwork
                let w = maxX - minX + 2
                let h = maxY - minY + 2
                let side = max(w, h)
                let cx = (minX + maxX) / 2
                let cy = (minY + maxY) / 2
                let cropX = max(0, min(pixelSize - side, cx - side / 2))
                let cropY = max(0, min(pixelSize - side, cy - side / 2))
                let cropRect = CGRect(x: cropX, y: cropY, width: min(side, pixelSize - cropX), height: min(side, pixelSize - cropY))
                if let croppedCG = cg.cropping(to: cropRect) {
                    return NSImage(cgImage: croppedCG, size: NSSize(width: cropRect.width, height: cropRect.height))
                }
            }
        }

        let result = NSImage(size: targetSize)
        result.addRepresentation(rep)
        return result
    }

    func appIcon(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = appIconCache.object(forKey: bundleID as NSString) {
            return cached
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let raw = NSWorkspace.shared.icon(forFile: url.path)
            let crisp = renderHighResIcon(raw, pixelSize: 256, trimTransparentPadding: true)
            appIconCache.setObject(crisp, forKey: bundleID as NSString)
            return crisp
        }
        return nil
    }

    func fileIcon(forPath path: String) -> NSImage {
        let key = ("file:" + path) as NSString
        if let cached = appIconCache.object(forKey: key) {
            return cached
        }
        let raw = NSWorkspace.shared.icon(forFile: path)
        let crisp = renderHighResIcon(raw, pixelSize: 256, trimTransparentPadding: false)
        appIconCache.setObject(crisp, forKey: key)
        return crisp
    }

    func appHeaderHex(for bundleID: String?) -> String? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = appColorCache.object(forKey: bundleID as NSString) {
            return cached as String
        }
        if let icon = appIcon(for: bundleID), let hex = ColorParser.dominantHex(from: icon) {
            appColorCache.setObject(hex as NSString, forKey: bundleID as NSString)
            return hex
        }
        return nil
    }

    // MARK: - Link Metadata Fetch

    func fetchLinkMetadata(for urlString: String) async -> LinkMetadata? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<400).contains(http.statusCode),
              let html = String(data: data.prefix(150_000), encoding: .utf8) ?? String(data: data.prefix(150_000), encoding: .isoLatin1) else {
            return LinkMetadata(title: nil, host: url.host, description: nil, faviconPath: nil)
        }

        let title = extractMeta(in: html, property: "og:title")
            ?? extractMeta(in: html, name: "twitter:title")
            ?? extractTag(in: html, tag: "title")
        let desc = extractMeta(in: html, property: "og:description")
            ?? extractMeta(in: html, name: "twitter:description")
            ?? extractMeta(in: html, name: "description")
        let ogImageRaw = extractMeta(in: html, property: "og:image")
            ?? extractMeta(in: html, name: "twitter:image")

        var previewFileName: String? = nil
        if let rawImg = ogImageRaw?.decodingHTMLEntities(),
           let imgURL = URL(string: rawImg, relativeTo: url)?.absoluteURL,
           let imgScheme = imgURL.scheme?.lowercased(),
           (imgScheme == "http" || imgScheme == "https") {
            previewFileName = await downloadLinkPreviewImage(from: imgURL)
        }

        return LinkMetadata(
            title: title?.decodingHTMLEntities(),
            host: url.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression),
            description: desc?.decodingHTMLEntities(),
            faviconPath: nil,
            previewImageFileName: previewFileName
        )
    }

    private func downloadLinkPreviewImage(from url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<400).contains(http.statusCode),
              data.count > 200,
              data.count < 8_000_000,
              let src = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 560
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let nsImg = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        return saveImage(nsImg)?.fileName
    }

    private func extractTag(in html: String, tag: String) -> String? {
        let pattern = "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let cleaned = html[range].trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return cleaned.isEmpty ? nil : cleaned
    }

    private func extractMeta(in html: String, property: String? = nil, name: String? = nil) -> String? {
        let attr = property != nil ? "property" : "name"
        let key = property ?? name ?? ""
        let patterns = [
            "<meta[^>]*\(attr)=[\"']\(key)[\"'][^>]*content=[\"']([^\"']+)[\"']",
            "<meta[^>]*content=[\"']([^\"']+)[\"'][^>]*\(attr)=[\"']\(key)[\"']"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                let val = String(html[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty { return val }
            }
        }
        return nil
    }

    // MARK: - Hashing

    func sha256(_ string: String) -> String {
        sha256(Data(string.utf8))
    }

    func sha256(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

private extension String {
    func decodingHTMLEntities() -> String {
        self.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
