import AppKit
print("Stage-only paired benchmark: normal blending against copy blending; parser, IOSurface allocation, IPC and reply validation are excluded.")
func sample(_ name: String, width: Int, height: Int) {
    let size = CGRect(x: 0, y: 0, width: width, height: height)
    let source = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    source.setFillColor(CGColor(red: 0.7, green: 0.4, blue: 0.2, alpha: 0.4)); source.fill(size)
    let image = source.makeImage()!
    let target = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    var normal: [UInt64] = [], copy: [UInt64] = []
    for i in 0..<64 {
        for mode: CGBlendMode in i % 2 == 0 ? [.normal, .copy] : [.copy, .normal] {
            memset(target.data!, 0, width * height * 4)
            let start = DispatchTime.now().uptimeNanoseconds
            target.setBlendMode(mode); target.draw(image, in: size)
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            if i >= 4 { if mode == .normal { normal.append(elapsed) } else { copy.append(elapsed) } }
        }
    }
    var expected: Data?
    for mode: CGBlendMode in [.normal, .copy] {
        memset(target.data!, 0, width * height * 4)
        target.setBlendMode(mode)
        target.draw(image, in: size)
        let pixels = Data(bytes: target.data!, count: width * height * 4)
        if let expected { precondition(pixels == expected) } else { expected = pixels }
    }
    normal.sort(); copy.sort()
    print(name, "normal_median_ns", normal[30], "copy_median_ns", copy[30], "ratio", Double(copy[30]) / Double(normal[30]))
}
sample("portrait", width: 612, height: 792)
