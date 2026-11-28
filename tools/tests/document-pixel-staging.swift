import Foundation
import AppKit
import CommonCrypto
print("Local stage microbenchmark; IOSurface allocation, XPC and Vision are excluded.")
let width = 6000, height = 3375, row = 24000, size = 6000 * 3375 * 4
func context() -> CGContext { CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)! }
let source = context()
source.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.3, alpha: 0.5))
source.fill(CGRect(x: 0, y: 0, width: width, height: height))
let image = source.makeImage()!
var result = [UInt8](repeating: 0, count: 32)
let target = context()
func measure(_ name: String, _ block: () -> Void) {
    var samples: [Double] = []
    for index in 0 ..< 34 {
        let start = DispatchTime.now().uptimeNanoseconds
        autoreleasepool { block() }
        let delta = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        if index >= 4 { samples.append(delta) }
    }
    samples.sort()
    print(name, "median_ms", (samples[14] + samples[15]) / 2, "p95_ms", samples[28])
}
measure("sha256_81mb") { CC_SHA256(target.data, CC_LONG(size), &result) }
measure("memset_81mb") { memset(target.data, 0, size) }
measure("draw_normal") { target.setBlendMode(.normal); target.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }
measure("draw_copy") { target.setBlendMode(.copy); target.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) }
measure("reserve_digest_scratch") {
    let scratch = CGContext(data: nil, width: width, height: 64, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    precondition(scratch?.height == 64)
}
