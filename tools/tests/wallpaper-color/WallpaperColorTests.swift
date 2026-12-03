import XCTest
import Cocoa
import ImageIO
import CoreServices

struct DisplaySpace {
    let space: CGColorSpace
    static let displayP3 = DisplaySpace(space: CGColorSpace(name: CGColorSpace.displayP3)!)
}
enum MediaBoxContent {
    static func read(path: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path)) }
    @discardableResult static func write(_ data: Data, to path: String) -> Bool { do { try data.write(to: URL(fileURLWithPath: path)); return true } catch { return false } }
}
func isolatedCGImage(data: Data, displayColorSpace: DisplaySpace? = nil, preservingSourceColorSpace: Bool = false) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let space = displayColorSpace?.space ?? (preservingSourceColorSpace ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!)
    let bitmapInfo = preservingSourceColorSpace && image.bitmapInfo.contains(.floatComponents) ? image.bitmapInfo.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bytesPerRow: 0, space: space, bitmapInfo: bitmapInfo) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}
func imageChannelDepth(atPath path: String) -> Int? {
    guard let data = MediaBoxContent.read(path: path), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyDepth] as? Int
}
extension NSImage {
    convenience init?(isolatedData data: Data, displayColorSpace: DisplaySpace? = nil, preservingSourceColorSpace: Bool = false) {
        guard let image = isolatedCGImage(data: data, displayColorSpace: displayColorSpace, preservingSourceColorSpace: preservingSourceColorSpace) else { return nil }
        self.init(cgImage: image, size: CGSize(width: image.width, height: image.height))
    }
    var _cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
extension CGSize { var bounds: CGRect { CGRect(origin: .zero, size: self) } }
func generateImage(_ size: CGSize, contextGenerator: (CGSize, CGContext) -> Void, scale: CGFloat) -> CGImage? {
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    contextGenerator(size, context)
    return context.makeImage()
}
struct WallpaperSettings { let intensity: Int?; let colors: [Int] }
__HELPERS__
__REWRITE__
func darkVariant(out: String, darkUrl: URL, settings: WallpaperSettings) {
__LOAD__
    guard let image else { return }
__DARK__
}
final class WallpaperColorTests: XCTestCase {
    func fixture(_ name: CFString, depth: Int) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: name))
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: depth, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0, 1, 0, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return try XCTUnwrap(context.makeImage())
    }
    func write(_ image: CGImage, path: URL, type: CFString = kUTTypePNG) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(path as CFURL, type, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
    func read(_ path: URL) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(path as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }
    func green(_ image: CGImage, space: CGColorSpace) throws -> [Double] {
        var rgba = [Float](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return rgba.map(Double.init)
    }
    func floatingFixture() throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [-0.2, 1.1, 0.1, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return try XCTUnwrap(context.makeImage())
    }
    func testFloatWallpaperMigrationLeavesOriginalBytesUntouched() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: path) }
        try write(try floatingFixture(), path: path, type: kUTTypeTIFF)
        let original = try Data(contentsOf: path)
        XCTAssertFalse(rewritePNGWithEightBitChannels(atPath: path.path))
        XCTAssertEqual(try Data(contentsOf: path), original)
    }
    func testFloatDarkVariantUsesTIFFAndPreservesExtendedComponents() throws {
        for intensity in [0, 90] {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            let dark = path.appendingPathExtension("dark.png")
            defer { try? FileManager.default.removeItem(at: path); try? FileManager.default.removeItem(at: dark) }
            let original = try floatingFixture()
            try write(original, path: path, type: kUTTypeTIFF)
            darkVariant(out: path.path, darkUrl: dark, settings: WallpaperSettings(intensity: intensity, colors: []))
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(dark as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, kUTTypeTIFF as String)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertTrue(image.bitmapInfo.contains(.floatComponents))
            let expected = try green(original, space: original.colorSpace!)
            let actual = try green(image, space: original.colorSpace!)
            let multiplier = intensity == 0 ? 1.0 : 0.9
            for component in 0 ..< 3 {
                XCTAssertEqual(actual[component], expected[component] * multiplier, accuracy: 0.002)
            }
        }
    }
    func testFloatPatternDarkVariantPreservesTransparency() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let dark = path.appendingPathExtension("dark.png")
        defer { try? FileManager.default.removeItem(at: path); try? FileManager.default.removeItem(at: dark) }
        let original = try floatingFixture()
        try write(original, path: path, type: kUTTypeTIFF)
        darkVariant(out: path.path, darkUrl: dark, settings: WallpaperSettings(intensity: 90, colors: [0, 1]))
        let image = try read(dark)
        let components = try green(image, space: original.colorSpace!)
        XCTAssertEqual(components[3], 0.1, accuracy: 0.002)
        for component in 0 ..< 3 { XCTAssertEqual(components[component], 0, accuracy: 0.002) }
    }
    func testSixteenBitWallpaperMigrationPreservesAdobeAndRec2020Greens() throws {
        for name in [CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020, CGColorSpace.sRGB] {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: path) }
            let original = try fixture(name, depth: 16)
            try write(original, path: path)
            XCTAssertTrue(rewritePNGWithEightBitChannels(atPath: path.path))
            let rewritten = try read(path)
            XCTAssertEqual(rewritten.bitsPerComponent, 8)
            let components = try green(rewritten, space: original.colorSpace!)
            XCTAssertEqual(components[0], 0, accuracy: 0.02)
            XCTAssertEqual(components[1], 1, accuracy: 0.02)
            XCTAssertEqual(components[2], 0, accuracy: 0.02)
            XCTAssertFalse(rewritePNGWithEightBitChannels(atPath: path.path))
        }
    }
    func testDarkVariantPreservesEightAndSixteenBitSourceGamut() throws {
        for name in [CGColorSpace.adobeRGB1998, CGColorSpace.itur_2020, CGColorSpace.displayP3, CGColorSpace.sRGB] {
            for depth in [8, 16] {
                for intensity in [0, 90] {
                    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
                    let dark = path.appendingPathExtension("dark.png")
                    defer { try? FileManager.default.removeItem(at: path); try? FileManager.default.removeItem(at: dark) }
                    let original = try fixture(name, depth: depth)
                    try write(original, path: path)
                    darkVariant(out: path.path, darkUrl: dark, settings: WallpaperSettings(intensity: intensity, colors: []))
                    let image = try read(dark)
                    let expected = intensity == 0 ? 1.0 : 0.9
                    let components = try green(image, space: original.colorSpace!)
                    XCTAssertEqual(components[0], 0, accuracy: 0.03)
                    XCTAssertEqual(components[1], expected, accuracy: 0.03)
                    XCTAssertEqual(components[2], 0, accuracy: 0.03)
                }
            }
        }
    }
}
