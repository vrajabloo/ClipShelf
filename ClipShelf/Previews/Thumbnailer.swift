import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Creates and loads the small versions of copied images that cards show.
/// Everything here is safe to call from a background thread.
enum Thumbnailer {
    /// A card is 246 x 110 pt; thumbnails cover it at 2x.
    static let coveredPixelSize = CGSize(width: 492, height: 220)
    static let maxPixelSize = 2_048

    /// Creates the thumbnail file for an image in `store`, unless it exists.
    @discardableResult
    static func createThumbnail(forImageNamed name: String, in store: ImageFileStore) -> Bool {
        if store.vault != nil { return true }
        let destination = store.thumbnailURL(for: name)
        if FileManager.default.fileExists(atPath: destination.path) { return true }
        guard let thumbnail = makeThumbnail(ofImageAt: store.url(for: name)) else { return false }
        return write(thumbnail, to: destination)
    }

    /// Loads the thumbnail of an image, creating it first if needed.
    static func thumbnail(forImageNamed name: String, in store: ImageFileStore) -> CGImage? {
        if store.vault != nil {
            guard let data = try? store.data(for: name),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return downsample(source)
        }
        let url = store.thumbnailURL(for: name)
        if let cached = load(url) { return cached }
        guard let thumbnail = makeThumbnail(ofImageAt: store.url(for: name)) else { return nil }
        write(thumbnail, to: url)
        return thumbnail
    }

    /// Decodes a downsampled version of the image, just large enough to fill
    /// a card when cropped to its aspect ratio.
    static func makeThumbnail(ofImageAt url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0
        else { return nil }

        return downsample(source)
    }

    private static func downsample(_ source: CGImageSource) -> CGImage? {
        var longestSide = 720
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           width > 0, height > 0 {
            longestSide = longestSideToCoverCard(imageWidth: width, imageHeight: height)
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The longest-side length a thumbnail needs so that, scaled to fill the
    /// card, it is not upsampled. Never larger than the image itself.
    static func longestSideToCoverCard(imageWidth: Double, imageHeight: Double) -> Int {
        let scale = max(coveredPixelSize.width / imageWidth, coveredPixelSize.height / imageHeight)
        let longest = max(imageWidth, imageHeight)
        let needed = (longest * min(scale, 1)).rounded(.up)
        return Int(min(max(needed, 1), Double(maxPixelSize)))
    }

    @discardableResult
    private static func write(_ image: CGImage, to url: URL) -> Bool {
        let hasAlpha: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: hasAlpha = false
        default: hasAlpha = true
        }
        let type = hasAlpha ? UTType.png : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            return false
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    private static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0
        else { return nil }
        let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
    }
}
