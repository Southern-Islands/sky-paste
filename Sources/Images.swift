import AppKit
import ImageIO
import UniformTypeIdentifiers

// Keep the original pixel counts alongside the bounded thumbnail. Neither the
// thumbnail's dimensions nor the NSImage's point size describe the source.
struct ClipImage {
    let bitmap: CGImage
    let pixelWidth: Int
    let pixelHeight: Int
    var dimensions: String { "\(pixelWidth) × \(pixelHeight)" }
    var image: NSImage { NSImage(cgImage: bitmap, size: .zero) }

    static func preview(_ data: Data, size: Int) -> NSImage? {
        ClipImage(data, size: size)?.image
    }
    static func thumbnail(_ data: Data, size: Int) -> CGImage? {
        ClipImage(data, size: size)?.bitmap
    }

    // Do not open URLs or hand arbitrary file formats to NSImage.
    init?(_ data: Data, size: Int) {
        guard (1...16384).contains(size), Capacity.fits(data.count),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == UTType.png.identifier || type == UTType.tiff.identifier,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...16384).contains(width), (1...16384).contains(height),
              width <= 24_000_000 / height, Capacity.fits(width * height) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        bitmap = thumbnail
        pixelWidth = width
        pixelHeight = height
    }
}
