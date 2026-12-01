import AppKit
import ImageIO

/// Original responses use a disk cache; only display-sized bitmaps stay in the views.
nonisolated enum ImagePreviewLoader {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("GotifyImagePreviews", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 64 * 1024 * 1024, directory: directory)
        return URLSession(configuration: configuration)
    }()

    @concurrent
    static func load(from url: URL, fitting size: CGSize, scale: CGFloat) async throws -> CGImage {
        let (data, response) = try await session.data(from: url)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let image = try await decode(data: data, fitting: size, scale: scale)
        try Task.checkCancellation()
        return image
    }

    @concurrent
    static func decode(data: Data, fitting size: CGSize, scale: CGFloat) async throws -> CGImage {
        try Task.checkCancellation()
        if let thumbnail = autoreleasepool(invoking: { thumbnail(data: data, fitting: size, scale: scale) }) {
            return thumbnail
        }
        // Preserve AppKit-supported formats (such as PDF) without retaining an original NSImage.
        return try await rasterizedFallback(data: data, fitting: size, scale: scale)
    }

    private static func thumbnail(data: Data, fitting size: CGSize, scale: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let rotates = (5...8).contains(orientation)
        let original = CGSize(width: rotates ? height.doubleValue : width.doubleValue,
                              height: rotates ? width.doubleValue : height.doubleValue)
        guard let pixels = fittedPixels(original: original, fitting: size, scale: scale) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pixels.width, pixels.height)
        ] as CFDictionary)
    }

    private static func fittedPixels(original: CGSize, fitting size: CGSize, scale: CGFloat) -> CGSize? {
        guard original.width.isFinite, original.height.isFinite, original.width > 0, original.height > 0,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              scale.isFinite, scale > 0 else { return nil }
        let ratio = min(size.width * scale / original.width, size.height * scale / original.height)
        return CGSize(width: max(1, ceil(original.width * ratio)), height: max(1, ceil(original.height * ratio)))
    }

    @MainActor
    private static func rasterizedFallback(data: Data, fitting size: CGSize, scale: CGFloat) throws -> CGImage {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let image = NSImage(data: data),
                  let pixels = fittedPixels(original: image.size, fitting: size, scale: scale),
                  let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(pixels.width), pixelsHigh: Int(pixels.height),
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                throw URLError(.cannotDecodeContentData)
            }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            image.draw(in: NSRect(origin: .zero, size: pixels), from: .zero, operation: .copy, fraction: 1)
            guard let result = bitmap.cgImage else { throw URLError(.cannotDecodeContentData) }
            return result
        }
    }
}
