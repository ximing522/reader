import Foundation
import UIKit
import ImageIO
import CryptoKit

/// 高性能封面多级缓存服务（L1 NSCache 内存缓存 + L2 磁盘缓存 + ImageIO 后台降采样解码 + 并发请求去重）
/// 彻底替代原生 AsyncImage 的无缓存重复解码问题，保障书架与搜书列表 120fps 顺滑滚动。
final class ImageCacheService: @unchecked Sendable {
    static let shared = ImageCacheService()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let cacheDir: URL
    private let ioQueue = DispatchQueue(label: "com.ximing522.reader.imagecache", qos: .userInitiated, attributes: .concurrent)
    private let lock = NSLock()
    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]

    private init() {
        memoryCache.countLimit = 240
        memoryCache.totalCostLimit = 64 * 1024 * 1024 // 64 MB 内存上限

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.cacheDir = caches.appendingPathComponent("CoverImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        // 系统内存紧张时自动释放 L1 内存缓存（L2 磁盘缓存保留），避免闪退
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.memoryCache.removeAllObjects()
        }
    }

    /// 同步命中 L1 内存缓存（在 SwiftUI init/body 首帧零闪烁直接渲染）
    func memoryCachedImage(for key: String) -> UIImage? {
        memoryCache.object(forKey: key as NSString)
    }

    /// 异步获取图片（支持 http/https 网络封面与本地沙盒封面路径，全部后台降采样解码后再返回）
    func loadImage(source: String, maxPixelSize: CGFloat = 320) async -> UIImage? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let mem = memoryCachedImage(for: trimmed) {
            return mem
        }

        // 请求去重：相同 URL 正在加载时复用同一 Task
        lock.lock()
        if let existingTask = inFlightTasks[trimmed] {
            lock.unlock()
            return await existingTask.value
        }
        let task = Task.detached(priority: .userInitiated) { [weak self] () -> UIImage? in
            guard let self else { return nil }
            let image = await self.fetchAndDecode(source: trimmed, maxPixelSize: maxPixelSize)
            if let image {
                let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
                self.memoryCache.setObject(image, forKey: trimmed as NSString, cost: max(cost, 1))
            }
            self.removeInFlight(for: trimmed)
            return image
        }
        inFlightTasks[trimmed] = task
        lock.unlock()

        return await task.value
    }

    func clearDiskCache() {
        memoryCache.removeAllObjects()
        ioQueue.async(flags: .barrier) { [cacheDir] in
            try? FileManager.default.removeItem(at: cacheDir)
            try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        }
    }

    /// 统计封面图片磁盘缓存总大小（字节）
    func diskCacheSizeBytes() async -> Int64 {
        let dir = cacheDir
        return await Task.detached(priority: .utility) {
            guard let enumerator = FileManager.default.enumerator(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return 0 }
            var total: Int64 = 0
            for case let fileURL as URL in enumerator {
                if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
                   let size = values.fileSize {
                    total += Int64(size)
                }
            }
            return total
        }.value
    }

    /// 后台预热一批封面缩略图至 L1 内存缓存（限 4 并发低优先级，让书架与搜索结果滚入视口前零闪烁直接命中）
    func prefetch(sources: [String], maxPixelSize: CGFloat = 320) {
        let pending = sources
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && memoryCachedImage(for: $0) == nil }
        guard !pending.isEmpty else { return }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let targets = Array(pending.prefix(24))
            var idx = 0
            let maxConcurrent = 4
            await withTaskGroup(of: Void.self) { group in
                while idx < min(maxConcurrent, targets.count) {
                    let src = targets[idx]
                    idx += 1
                    group.addTask { _ = await self.loadImage(source: src, maxPixelSize: maxPixelSize) }
                }
                while await group.next() != nil {
                    if idx < targets.count {
                        let src = targets[idx]
                        idx += 1
                        group.addTask { _ = await self.loadImage(source: src, maxPixelSize: maxPixelSize) }
                    }
                }
            }
        }
    }

    // MARK: - 内部解码与磁盘缓存

    private func removeInFlight(for key: String) {
        lock.lock()
        inFlightTasks.removeValue(forKey: key)
        lock.unlock()
    }

    private func fetchAndDecode(source: String, maxPixelSize: CGFloat) async -> UIImage? {
        // 1. 本地沙盒图片路径（EPUB / PDF 封面）
        if !source.hasPrefix("http://") && !source.hasPrefix("https://") {
            let fileURL = URL(fileURLWithPath: source)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
            return Self.downsampleImage(at: fileURL, maxPixelSize: maxPixelSize)
        }

        // 2. 检查 L2 磁盘缓存
        let diskURL = cacheFileURL(for: source)
        if FileManager.default.fileExists(atPath: diskURL.path),
           let decoded = Self.downsampleImage(at: diskURL, maxPixelSize: maxPixelSize) {
            return decoded
        }

        // 3. 网络下载并落盘后后台降采样解码
        guard let data = try? await NetworkClient.shared.fetchData(urlString: source), !data.isEmpty else {
            return nil
        }
        try? data.write(to: diskURL, options: .atomic)
        return Self.downsampleImage(data: data, maxPixelSize: maxPixelSize)
    }

    private func cacheFileURL(for key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent(hash + ".img")
    }

    /// 使用 Apple ImageIO 在后台线程按目标像素尺寸直接生成缩略位图，避免解码超大原图造成内存暴涨与主线程掉帧
    private static func downsampleImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let imageSource = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        return createThumbnail(from: imageSource, maxPixelSize: maxPixelSize)
    }

    private static func downsampleImage(data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let imageSource = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        return createThumbnail(from: imageSource, maxPixelSize: maxPixelSize)
    }

    private static func createThumbnail(from source: CGImageSource, maxPixelSize: CGFloat) -> UIImage? {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
