import AppKit

enum LabPixels {
    static func capture(_ window: NSWindow) -> CGImage? {
        typealias CaptureFunction = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW), let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let capture = unsafeBitCast(symbol, to: CaptureFunction.self)
        return capture(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue()
    }

    static func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    static func differing(_ a: CGImage, _ b: CGImage) -> (Int, Int) {
        guard a.width == b.width, a.height == b.height else { return (-1, -1) }
        let pa = pixels(a), pb = pixels(b)
        var n = 0, worst = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            var d = 0
            for c in 0..<3 { d = max(d, abs(Int(pa[i + c]) - Int(pb[i + c]))) }
            worst = max(worst, d)
            if d > 2 { n += 1 }
        }
        return (n, worst)
    }

    static func write(_ image: CGImage, _ path: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
