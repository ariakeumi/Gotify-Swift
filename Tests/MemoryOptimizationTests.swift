import AppKit
import ImageIO
import UniformTypeIdentifiers

func runImageMemoryTests() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    func writeImage(name: String, width: Int, height: Int, orientation: Int = 1) -> URL {
        let file = directory.appendingPathComponent(name)
        autoreleasepool {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.8, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            precondition(CGImageDestinationFinalize(destination))
        }
        return file
    }

    let square = writeImage(name: "square.jpg", width: 3072, height: 3072)
    let collapsed = try await ImagePreviewLoader.decode(data: Data(contentsOf: square), fitting: CGSize(width: 600, height: 180), scale: 2)
    precondition(collapsed.width == 360 && collapsed.height == 360)
    let expanded = try await ImagePreviewLoader.decode(data: Data(contentsOf: square), fitting: CGSize(width: 600, height: 280), scale: 2)
    precondition(expanded.width == 560 && expanded.height == 560)
    let standard = try await ImagePreviewLoader.decode(data: Data(contentsOf: square), fitting: CGSize(width: 600, height: 180), scale: 1)
    precondition(standard.width == 180 && standard.height == 180)
    let oldBytes = autoreleasepool { () -> Int in
        let source = CGImageSourceCreateWithURL(square as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)!
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1536
        ] as CFDictionary)!
        return image.bytesPerRow * image.height
    }
    let newBytes = collapsed.bytesPerRow * collapsed.height
    precondition(newBytes < oldBytes / 8)
    print("PASS: square preview bitmap \(oldBytes) -> \(newBytes) bytes; collapse, expand and display scale respected")

    let portrait = writeImage(name: "rotated.jpg", width: 3000, height: 1500, orientation: 6)
    let rotated = try await ImagePreviewLoader.decode(data: Data(contentsOf: portrait), fitting: CGSize(width: 600, height: 180), scale: 2)
    precondition(rotated.width == 180 && rotated.height == 360)
    let landscape = try await ImagePreviewLoader.decode(data: Data(contentsOf: portrait), fitting: CGSize(width: 80, height: 280), scale: 2)
    precondition(landscape.width == 160 && landscape.height == 320)
    print("PASS: EXIF rotation and both preview dimensions constrain decoding")

    let pdf = directory.appendingPathComponent("vector.pdf")
    var box = CGRect(x: 0, y: 0, width: 800, height: 400)
    let context = CGContext(pdf as CFURL, mediaBox: &box, nil)!
    context.beginPDFPage(nil)
    context.setFillColor(CGColor(red: 0, green: 0.7, blue: 0, alpha: 1))
    context.fill(box)
    context.endPDFPage()
    context.closePDF()
    let vector = try await ImagePreviewLoader.decode(data: Data(contentsOf: pdf), fitting: CGSize(width: 300, height: 150), scale: 2)
    precondition(vector.width == 600 && vector.height == 300)
    print("PASS: AppKit fallback rasterizes vector images at preview size")

    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await ImagePreviewLoader.decode(data: Data(contentsOf: square), fitting: CGSize(width: 600, height: 180), scale: 2)
    }
    cancelled.cancel()
    do {
        _ = try await cancelled.value
        preconditionFailure("Cancelled preview unexpectedly completed")
    } catch is CancellationError {}

    let cache = AppIconCache(directory: directory.appendingPathComponent("icons", isDirectory: true))
    let original = Data(repeating: 7, count: 1024 * 1024)
    await cache.store(original, forKey: "app")
    let loaded = await cache.load(forKey: "app")
    precondition(loaded == original)
    try FileManager.default.removeItem(at: directory.appendingPathComponent("icons/app"))
    let removed = await cache.load(forKey: "app")
    precondition(removed == nil, "Original icon bytes must not survive in a memory cache")
    print("PASS: icon originals round-trip through disk without a retained memory copy")
}

@MainActor
func runMessageCacheTests(_ viewModel: MainViewModel) async throws {
    let controller = MessageListController(toolbarClearance: 52)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 520), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = controller.scrollView
    defer { controller.stop(); window.close() }
    func layout() {
        controller.update(viewModel: viewModel)
        controller.scrollView.layoutSubtreeIfNeeded()
        controller.tableView.layoutSubtreeIfNeeded()
    }
    layout()
    let count = controller.messages.count
    precondition(count > MessageListController.layoutCacheLimit * 4)
    let firstID = controller.messages[0].id
    let firstHeight = controller.tableView.rect(ofRow: 0).height
    var heights: [CGFloat] = []
    for row in 0..<count {
        heights.append(controller.tableView(controller.tableView, heightOfRow: row))
    }
    precondition(controller.layouts.count <= MessageListController.layoutCacheLimit)
    for row in stride(from: count - 1, through: 0, by: -1) {
        controller.tableView.scrollRowToVisible(row)
        controller.tableView.layoutSubtreeIfNeeded()
        precondition(controller.tableView(controller.tableView, heightOfRow: row) == heights[row])
        precondition(controller.layouts.count <= MessageListController.layoutCacheLimit)
    }
    precondition(controller.messages.count == count)
    print("PASS: \(count) history rows retain at most \(controller.layouts.count) full layouts and preserve evicted row heights")

    controller.toggleExpanded(firstID)
    for _ in 0..<500 {
        if controller.tableView.rect(ofRow: 0).height > firstHeight { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let expandedHeight = controller.tableView.rect(ofRow: 0).height
    precondition(expandedHeight > firstHeight)
    for row in stride(from: 10, to: count, by: 10) {
        controller.tableView.scrollRowToVisible(row)
        controller.tableView.layoutSubtreeIfNeeded()
    }
    precondition(controller.layouts[firstID] == nil)
    controller.tableView.scrollRowToVisible(0)
    controller.tableView.layoutSubtreeIfNeeded()
    precondition(controller.tableView.rect(ofRow: 0).height == expandedHeight)
    window.setContentSize(NSSize(width: 420, height: 520))
    layout()
    precondition(controller.tableView.rect(ofRow: 0).height >= expandedHeight)
    controller.toggleExpanded(firstID)
    precondition(controller.tableView.rect(ofRow: 0).height < expandedHeight)
    print("PASS: expanded row survives cache eviction and resizing, then collapses correctly")

    controller.stop()
    precondition(controller.messages.isEmpty && controller.layouts.isEmpty)
    precondition(controller.tableView.numberOfRows == 0 && controller.scrollView.documentView == nil)
    print("PASS: stopping explicitly releases cached layouts, messages and native rows")
}
