import AppKit
import ImageIO
import CoreImage

/// Loads and fully decodes images away from the main thread, coalesces duplicate
/// requests, and keeps decoded pixels in a memory-bounded cache.
final class ImagePipeline: @unchecked Sendable {
    typealias Decoder = (URL) -> NSImage?
    typealias Completion = (NSImage?) -> Void

    private let cache = NSCache<NSURL, NSImage>()
    private let decodeQueue = DispatchQueue(
        label: "ns.glass-photo-viewer.image-decoder",
        qos: .userInitiated
    )
    private let stateLock = NSLock()
    private var completions: [URL: [Completion]] = [:]
    private let decoder: Decoder

    init(
        cacheByteLimit: Int = 512 * 1_024 * 1_024,
        decoder: @escaping Decoder = ImagePipeline.decodeImage
    ) {
        cache.totalCostLimit = cacheByteLimit
        self.decoder = decoder
    }

    func cachedImage(for url: URL) -> NSImage? {
        cache.object(forKey: url as NSURL)
    }

    func removeCachedImage(for url: URL) {
        cache.removeObject(forKey: url as NSURL)
    }

    func request(_ url: URL, completion: @escaping Completion) {
        if let image = cachedImage(for: url) {
            DispatchQueue.main.async {
                completion(image)
            }
            return
        }

        stateLock.lock()
        if completions[url] != nil {
            completions[url, default: []].append(completion)
            stateLock.unlock()
            return
        }
        completions[url] = [completion]
        stateLock.unlock()

        decodeQueue.async { [self] in
            let image = decoder(url)
            if let image {
                cache.setObject(image, forKey: url as NSURL, cost: Self.decodedCost(of: image))
            }

            stateLock.lock()
            let callbacks = completions.removeValue(forKey: url) ?? []
            stateLock.unlock()

            DispatchQueue.main.async {
                callbacks.forEach { $0(image) }
            }
        }
    }

    static func isSupportedImageExtension(_ ext: String) -> Bool {
        ["jpg","jpeg","png","webp","heic","heif","tiff","gif","bmp","dng","nef","cr2","arw","raf","svg"].contains(ext.lowercased())
    }

    static func decodeImageForTesting(at url: URL) -> NSImage? { decodeImage(at: url) }

    private static func decodeImage(at url: URL) -> NSImage? {
        if url.pathExtension.lowercased() == "svg" { return decodeSVG(at: url) }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else {
            return nil
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maximumDimension = max(width, height)
        guard maximumDimension > 0 else { return nil }

        let decodeOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, decodeOptions) else {
            return nil
        }

        return NSImage(cgImage: cgImage, size: .zero)
    }

    private static func decodeSVG(at url: URL) -> NSImage? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= 1_048_576,
              let document = String(data: data, encoding: .utf8),
              let image = SVGStaticRenderer.render(document) else { return nil }
        return image
    }

    private static func decodedCost(of image: NSImage) -> Int {
        guard let representation = image.representations.first else {
            return max(Int(image.size.width), 1) * max(Int(image.size.height), 1) * 4
        }
        let width = representation.pixelsWide > 0 ? representation.pixelsWide : Int(image.size.width)
        let height = representation.pixelsHigh > 0 ? representation.pixelsHigh : Int(image.size.height)
        return max(width, 1) * max(height, 1) * 4
    }
}
