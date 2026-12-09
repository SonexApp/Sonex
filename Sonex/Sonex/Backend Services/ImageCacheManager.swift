//
//  ImageCacheManager.swift
//  Sonex
//
//  Album cover cache (SNX-30, BUG-33). Memory → disk → network, all off the
//  main thread:
//  - one download per URL at a time (callers asking for the same cover share it);
//  - at most `maxConcurrentDownloads` downloads at once, so a crate's top
//    cards aren't queued behind a 300-record prefetch;
//  - images are decoded and downsampled here, not lazily on the main thread
//    when SwiftUI first draws them;
//  - the downloaded bytes are stored as-is (no JPEG re-encode).
//
//  Files live in Application Support, excluded from backup: the system won't
//  purge them like Caches (covers must survive for offline use) and
//  re-downloadable images don't belong in the user's backup. Least recently
//  used files go first once the folder passes `maxCacheSize`, and anything
//  unused for `maxCacheAge` is removed.
//

import SwiftUI
import ImageIO
import CryptoKit

actor ImageCacheManager {
    static let shared = ImageCacheManager()

    /// Longest edge, in pixels, of decoded covers (≈ a full-width card at 3×).
    static let maxPixelSize: CGFloat = 1000

    // NSCache is thread-safe, so views can read it synchronously.
    nonisolated(unsafe) private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 150
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()

    nonisolated private let cacheDirectory: URL
    private let maxCacheSize = 150 * 1024 * 1024 // 150 MB
    private let maxCacheAge: TimeInterval = 60 * 24 * 60 * 60 // 60 days
    private let maxConcurrentDownloads = 6

    private let session: URLSession
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var activeDownloads = 0
    private var downloadWaiters: [CheckedContinuation<Void, Never>] = []
    /// Running total of the folder's size; computed once, then kept up to date.
    private var diskSize: Int?

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        var directory = support.appendingPathComponent("ImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        cacheDirectory = directory

        // The old cache lived in Documents (backed up) with per-launch keys.
        let legacy = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ImageCache")
        try? FileManager.default.removeItem(at: legacy)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = nil // we keep our own copy on disk
        session = URLSession(configuration: config)

        let cache = memoryCache
        Task { @MainActor in
            NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil, queue: .main
            ) { _ in cache.removeAllObjects() }
        }
        Task { await self.removeExpiredFiles() }
    }

    // MARK: - Public

    /// Already-decoded cover, if it's in memory. Safe to call while building a view.
    nonisolated func memoryImage(for url: String) -> UIImage? {
        memoryCache.object(forKey: url as NSString)
    }

    /// Memory → disk → network. `nil` if the image can't be loaded (e.g. offline
    /// and never cached).
    func getImage(for url: String) async throws -> UIImage? {
        await image(for: url)
    }

    func image(for url: String) async -> UIImage? {
        guard !url.isEmpty else { return nil }
        if let image = memoryImage(for: url) { return image }
        if let task = inFlight[url] { return await task.value }

        let task = Task<UIImage?, Never> { await self.load(url) }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        return image
    }

    /// Makes sure each cover is on disk, without decoding it into memory.
    /// Used to warm the whole collection for offline use (BUG-33).
    func prefetchToDisk(_ urls: [String]) async {
        let missing = Array(Set(urls.filter { !$0.isEmpty && inFlight[$0] == nil && !isOnDisk($0) }))
        guard !missing.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for url in missing {
                group.addTask { _ = await self.downloadToDisk(url, urgent: false) }
            }
        }
    }

    /// Fire-and-forget version of `image(for:)`.
    nonisolated func preloadImage(for url: String) {
        Task { _ = await image(for: url) }
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDirectory)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = cacheDirectory
        try? directory.setResourceValues(values)
        diskSize = 0
    }

    func getCacheSize() -> Int {
        currentDiskSize()
    }

    // MARK: - Loading

    private func load(_ url: String) async -> UIImage? {
        if let data = readFromDisk(url), let image = Self.decode(data) {
            store(image, for: url)
            return image
        }
        guard let data = await downloadToDisk(url, urgent: true), let image = Self.decode(data) else { return nil }
        store(image, for: url)
        return image
    }

    /// Downloads one cover and saves its bytes. Returns the bytes, or `nil`.
    /// `urgent` (a cover on screen now) jumps ahead of queued prefetches.
    private func downloadToDisk(_ url: String, urgent: Bool) async -> Data? {
        guard let remote = CoverArtURL.display(url) else { return nil }
        await acquireDownloadSlot(urgent: urgent)
        defer { releaseDownloadSlot() }
        do {
            let (data, response) = try await session.data(from: remote)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            guard CGImageSourceCreateWithData(data as CFData, nil).map({ CGImageSourceGetCount($0) > 0 }) == true else {
                return nil
            }
            writeToDisk(data, for: url)
            return data
        } catch {
            return nil
        }
    }

    private func store(_ image: UIImage, for url: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memoryCache.setObject(image, forKey: url as NSString, cost: cost)
    }

    private func acquireDownloadSlot(urgent: Bool) async {
        if activeDownloads < maxConcurrentDownloads {
            activeDownloads += 1
            return
        }
        await withCheckedContinuation { waiter in
            if urgent { downloadWaiters.insert(waiter, at: 0) } else { downloadWaiters.append(waiter) }
        }
    }

    private func releaseDownloadSlot() {
        if downloadWaiters.isEmpty {
            activeDownloads -= 1
        } else {
            downloadWaiters.removeFirst().resume() // the slot passes straight on
        }
    }

    /// Decodes and downsamples now, so drawing the image later costs nothing.
    nonisolated private static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    // MARK: - Disk

    /// Stable file name for a URL (`String.hashValue` changes every launch — SNX-30).
    /// Keyed by the stored URL, so existing cache files stay valid.
    nonisolated private func fileURL(for url: String) -> URL {
        let key = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent("\(key).jpg")
    }

    private func isOnDisk(_ url: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: url).path)
    }

    private func readFromDisk(_ url: String) -> Data? {
        let file = fileURL(for: url)
        guard let data = try? Data(contentsOf: file) else { return nil }
        // Mark as recently used (expiry and size cleanup go by this date).
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return data
    }

    private func writeToDisk(_ data: Data, for url: String) {
        do {
            try data.write(to: fileURL(for: url), options: .atomic)
            diskSize = currentDiskSize() + data.count
            if let size = diskSize, size > maxCacheSize { trimToSize() }
        } catch {
            print("⚠️ [ImageCacheManager] Failed to save image: \(error)")
        }
    }

    private func currentDiskSize() -> Int {
        if let diskSize { return diskSize }
        let size = files(with: [.fileSizeKey]).reduce(0) { $0 + ($1.1.fileSize ?? 0) }
        diskSize = size
        return size
    }

    private func files(with keys: Set<URLResourceKey>) -> [(URL, URLResourceValues)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.compactMap { url in (try? url.resourceValues(forKeys: keys)).map { (url, $0) } }
    }

    private func removeExpiredFiles() {
        let now = Date()
        for (url, values) in files(with: [.contentModificationDateKey]) {
            if let date = values.contentModificationDate, now.timeIntervalSince(date) > maxCacheAge {
                try? FileManager.default.removeItem(at: url)
            }
        }
        diskSize = nil
    }

    /// Removes least-recently-used files until the folder is at 75% of the limit.
    private func trimToSize() {
        let sorted = files(with: [.contentModificationDateKey, .fileSizeKey])
            .sorted { ($0.1.contentModificationDate ?? .distantPast) < ($1.1.contentModificationDate ?? .distantPast) }
        var size = sorted.reduce(0) { $0 + ($1.1.fileSize ?? 0) }
        let target = maxCacheSize * 3 / 4
        for (url, values) in sorted where size > target {
            try? FileManager.default.removeItem(at: url)
            size -= values.fileSize ?? 0
        }
        diskSize = size
    }
}

// MARK: - CoverImage

/// Drop-in replacement for `AsyncImage` for album covers: same phase-based
/// content closure, but loads through `ImageCacheManager`, so covers show
/// offline, use Cover Art Archive thumbnails, and draw immediately when
/// already in memory (BUG-33).
struct CoverImage<Content: View>: View {
    let url: String?
    @ViewBuilder let content: (AsyncImagePhase) -> Content

    @State private var loaded: UIImage?
    @State private var loadedURL: String?
    @State private var failed = false

    init(url: String?, @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) {
        self.url = url
        self.content = content
    }

    var body: some View {
        content(phase)
            .task(id: url) {
                guard let url, !url.isEmpty else { failed = true; return }
                if loadedURL != url { loaded = nil; failed = false }
                if let image = await ImageCacheManager.shared.image(for: url) {
                    loaded = image
                    loadedURL = url
                } else {
                    failed = true
                }
            }
    }

    private var phase: AsyncImagePhase {
        if let url, let image = (loadedURL == url ? loaded : nil) ?? ImageCacheManager.shared.memoryImage(for: url) {
            return .success(Image(uiImage: image))
        }
        return failed ? .failure(URLError(.resourceUnavailable)) : .empty
    }
}
