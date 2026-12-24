import AppKit

/// Logos from the stores, small and ready to draw. Kept on disk by the system's web cache.
enum Logos {
    private static let memory = NSCache<NSString, NSImage>()
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.default
        settings.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 200 << 20, directory: URL(fileURLWithPath: "\(home)/Library/Caches/Shed/logos"))
        settings.requestCachePolicy = .returnCacheDataElseLoad
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    static func known(_ address: String) -> NSImage? { memory.object(forKey: address as NSString) }

    static func load(_ address: String) async -> NSImage? {
        guard let url = URL(string: address), url.scheme == "https", let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 5_000_000, let image = await Task.detached(operation: { small(data) }).value else { return nil }
        memory.setObject(image, forKey: address as NSString)
        return image
    }

    /// 128 pixels is enough, and some originals are 1000 wide.
    static func small(_ data: Data) -> NSImage? {
        guard let image = NSImage(data: data).flatMap(small) else { return nil }
        image.isTemplate = (image.representations.first as? NSBitmapImageRep).map(isOneColor) ?? false
        return image
    }

    static func small(_ image: NSImage) -> NSImage? {
        guard image.size.width > 0, image.size.height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let scale = min(128 / image.size.width, 128 / image.size.height), size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: (128 - size.width) / 2, y: (128 - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: NSSize(width: 64, height: 64))
        result.addRepresentation(bitmap)
        return result
    }

    /// Black or white shapes without a background. They follow the text color, or they would vanish in dark or light mode.
    private static func isOneColor(_ bitmap: NSBitmapImageRep) -> Bool {
        guard let bytes = bitmap.bitmapData else { return false }
        var solid = 0, clear = 0, dark = 0, light = 0
        for y in stride(from: 0, to: 128, by: 2) {
            for x in stride(from: 0, to: 128, by: 2) {
                let at = y * bitmap.bytesPerRow + x * 4, alpha = Int(bytes[at + 3])
                if alpha < 16 { clear += 1; continue }
                if alpha < 240 { continue }
                let color = [Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2])]
                solid += 1
                if color.max()! < 70 { dark += 1 } else if color.min()! > 225 { light += 1 }
            }
        }
        // A full dark tile with a light sign has both, and is fine as it is.
        return solid > 40 && clear > 400 && (dark * 100 > solid * 97 || light * 100 > solid * 97)
    }
}
