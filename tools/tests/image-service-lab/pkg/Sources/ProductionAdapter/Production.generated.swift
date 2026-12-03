import AppKit
import CoreMedia
import Accelerate
import ImageIO
import SwiftSignalKit
import ImageDecodeXPC

private enum System { static var backingScale: CGFloat = 1 }
public final class ImageDataTransformation {
    public let data: ImageRenderData
    public let prepare: ((TransformImageArguments, ImageRenderData, @escaping () -> Void) -> Void)?
    public let execute:(TransformImageArguments, ImageRenderData)->DrawingContext?
    public init(data: ImageRenderData = ImageRenderData(nil, nil, false), prepare: ((TransformImageArguments, ImageRenderData, @escaping () -> Void) -> Void)? = nil, execute:@escaping(TransformImageArguments, ImageRenderData)->DrawingContext? = { _, _ in return nil}) {
        self.data = data
        self.prepare = prepare
        self.execute = execute
    }
}

public final class ImageRenderData {
    public let thumbnailData: Data?
    public let fullSizeData:Data?
    public let fullSizeComplete:Bool
    public init(_ thumbnailData: Data?, _ fullSizeData: Data?, _ fullSizeComplete: Bool) {
        self.thumbnailData = thumbnailData
        self.fullSizeData = fullSizeData
        self.fullSizeComplete = fullSizeComplete
    }
}

public let deviceColorSpace: CGColorSpace = {
    return CGColorSpaceCreateDeviceRGB()

}()

private final class DisplayColorConversion {
    let colorSpace: CGColorSpace
    let converter: vImageConverter
    init(colorSpace: CGColorSpace, converter: vImageConverter) {
        self.colorSpace = colorSpace
        self.converter = converter
    }
}

private let displayColorConversion: Atomic<DisplayColorConversion?> = Atomic(value: nil)

public func setDisplayColorSpace(_ colorSpace: CGColorSpace?) {
    let settings = DeviceGraphicsContextSettings.shared
    guard let colorSpace = colorSpace, colorSpace.model == .rgb, !CFEqual(colorSpace, settings.colorSpace) else {
        _ = displayColorConversion.swap(nil)
        return
    }
    if let current = displayColorConversion.with({ $0 }), CFEqual(current.colorSpace, colorSpace) {
        return
    }
    var sourceFormat = vImage_CGImageFormat(bitsPerComponent: UInt32(settings.bitsPerComponent), bitsPerPixel: UInt32(settings.bitsPerPixel), colorSpace: Unmanaged.passUnretained(settings.colorSpace), bitmapInfo: settings.opaqueBitmapInfo, version: 0, decode: nil, renderingIntent: .defaultIntent)
    var destinationFormat = vImage_CGImageFormat(bitsPerComponent: UInt32(settings.bitsPerComponent), bitsPerPixel: UInt32(settings.bitsPerPixel), colorSpace: Unmanaged.passUnretained(colorSpace), bitmapInfo: settings.opaqueBitmapInfo, version: 0, decode: nil, renderingIntent: .defaultIntent)
    var error = vImage_Error(kvImageNoError)
    if let converter = vImageConverter_CreateWithCGImageFormat(&sourceFormat, &destinationFormat, nil, vImage_Flags(kvImageNoFlags), &error)?.takeRetainedValue(), error == kvImageNoError {
        _ = displayColorConversion.swap(DisplayColorConversion(colorSpace: colorSpace, converter: converter))
    } else {
        _ = displayColorConversion.swap(nil)
    }
}

public func convertPixelsToDisplayColorSpace(source: UnsafeRawPointer, destination: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) -> CGColorSpace? {
    guard width > 0, height > 0, let conversion = displayColorConversion.with({ $0 }) else {
        return nil
    }
    var sourceBuffer = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source), height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
    var destinationBuffer = vImage_Buffer(data: destination, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
    if source == UnsafeRawPointer(destination) {
        guard vImageConverter_MustOperateOutOfPlace(conversion.converter, &sourceBuffer, &destinationBuffer, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
            return nil
        }
    }
    let flags = width * height > 256 * 256 ? vImage_Flags(kvImageNoFlags) : vImage_Flags(kvImageDoNotTile)
    guard vImageConvert_AnyToAny(conversion.converter, &sourceBuffer, &destinationBuffer, nil, flags) == kvImageNoError else {
        return nil
    }
    return conversion.colorSpace
}

public func makeDisplayImage(_ image: CGImage) -> CGImage {
    let settings = DeviceGraphicsContextSettings.shared
    guard displayColorConversion.with({ $0 }) != nil, let colorSpace = image.colorSpace, CFEqual(colorSpace, settings.colorSpace), image.bitsPerComponent == settings.bitsPerComponent, image.bitsPerPixel == settings.bitsPerPixel, image.bitmapInfo == settings.opaqueBitmapInfo, image.decode == nil else {
        return image
    }
    let length = image.bytesPerRow * image.height
    guard let data = image.dataProvider?.data, CFDataGetLength(data) >= length, let destination = malloc(length) else {
        return image
    }
    let converted: CGColorSpace? = withExtendedLifetime(data) {
        guard let source = CFDataGetBytePtr(data) else {
            return nil
        }
        return convertPixelsToDisplayColorSpace(source: source, destination: destination, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow)
    }
    guard let displayColorSpace = converted else {
        free(destination)
        return image
    }
    guard let provider = CGDataProvider(dataInfo: nil, data: destination, size: length, releaseData: { _, data, _ in
        free(UnsafeMutableRawPointer(mutating: data))
    }) else {
        free(destination)
        return image
    }
    return CGImage(width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel, bytesPerRow: image.bytesPerRow, space: displayColorSpace, bitmapInfo: image.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent) ?? image
}

public func getSharedDevideGraphicsContextSettings(context: CGContext?) -> DeviceGraphicsContextSettings {
    struct OpaqueSettings {
        let rowAlignment: Int
        let bitsPerPixel: Int
        let bitsPerComponent: Int
        let opaqueBitmapInfo: CGBitmapInfo
        let colorSpace: CGColorSpace

        public init(context: CGContext?) {

            let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            self.rowAlignment =  context?.bytesPerRow ?? 32
            self.bitsPerPixel = context?.bitsPerPixel ?? 32
            self.bitsPerComponent = context?.bitsPerComponent ?? 8
            self.opaqueBitmapInfo = context?.bitmapInfo ?? bitmapInfo
            self.colorSpace = context?.colorSpace ?? deviceColorSpace

        }
    }

    let opaqueSettings: OpaqueSettings = .init(context: context)

    return DeviceGraphicsContextSettings(
        rowAlignment: opaqueSettings.rowAlignment,
        bitsPerPixel: opaqueSettings.bitsPerPixel,
        bitsPerComponent: opaqueSettings.bitsPerComponent,
        opaqueBitmapInfo: opaqueSettings.opaqueBitmapInfo,
        colorSpace: opaqueSettings.colorSpace
    )
}

public struct DeviceGraphicsContextSettings : Equatable {
    private static let installed: Atomic<DeviceGraphicsContextSettings?> = Atomic(value: nil)

    public static func install(_ context: CGContext?) {
        if let context = context {
            let size = NSMakeSize(CGFloat(1), CGFloat(1))

            let baseValue = context.bitsPerPixel * Int(size.width) / 8
            let bytesPerRow = (baseValue + 31) & ~0x1F
            let length = bytesPerRow * 2
            let bytes = malloc(length)!

            if context.colorSpace?.model != .rgb {
                _ = installed.swap(getSharedDevideGraphicsContextSettings(context: nil))
            } else {
                let ctx = CGContext(
                     data: bytes,
                     width: context.width,
                     height: context.height,
                     bitsPerComponent: context.bitsPerComponent,
                     bytesPerRow: bytesPerRow,
                     space: context.colorSpace ?? deviceColorSpace,
                     bitmapInfo: context.bitmapInfo.rawValue,
                     releaseCallback: nil,
                     releaseInfo: nil
                 )
                _ = installed.swap(getSharedDevideGraphicsContextSettings(context: ctx))
            }
        } else {
            _ = installed.swap(getSharedDevideGraphicsContextSettings(context: nil))
        }
    }

    public static var shared: DeviceGraphicsContextSettings {
        if let installed = installed.with ({ $0 }) {
            return installed
        } else {
            return getSharedDevideGraphicsContextSettings(context: nil)
        }
    }

    public let rowAlignment: Int
    public let bitsPerPixel: Int
    public let bitsPerComponent: Int
    public let opaqueBitmapInfo: CGBitmapInfo
    public let colorSpace: CGColorSpace

    public func bytesPerRow(forWidth width: Int) -> Int {
        let baseValue = self.bitsPerPixel * width / 8
        return (baseValue + 31) & ~0x1F
    }
}

public class DrawingContext {
    public let size: CGSize
    public let scale: CGFloat
    public let scaledSize: CGSize
    public let bytesPerRow: Int
    private let bitmapInfo: CGBitmapInfo
    public let length: Int

    public let bytes: UnsafeMutableRawPointer
    let provider: CGDataProvider?

    private let context: CGContext
    public private(set) var isHighQuality: Bool = true

    public func withContext(isHighQuality: Bool = true, _ f: (CGContext) -> ()) {

        self.isHighQuality = isHighQuality

        f(self.context)
    }

    deinit {
    }

    public func withFlippedContext(isHighQuality: Bool = true, horizontal: Bool = false, vertical: Bool = false, _ f: (CGContext) -> ()) {
        self.isHighQuality = isHighQuality

        let _context = self.context

        _context.translateBy(x: self.size.width / 2.0, y: self.size.height / 2.0)
        _context.scaleBy(x: horizontal ? -1.0 : 1.0, y: vertical ? -1.0 : 1.0)
        _context.translateBy(x: -self.size.width / 2.0, y: -self.size.height / 2.0)

        f(_context)

        _context.translateBy(x: self.size.width / 2.0, y: self.size.height / 2.0)
        _context.scaleBy(x: horizontal ? -1.0 : 1.0, y: vertical ? -1.0 : 1.0)
        _context.translateBy(x: -self.size.width / 2.0, y: -self.size.height / 2.0)
    }

    public init(size: CGSize, scale: CGFloat, clear: Bool = false) {
        let size = NSMakeSize(max(size.width, 1), max(size.height, 1))
        self.size = size

        let actualScale: CGFloat
        if scale.isZero {
            actualScale = System.backingScale
        } else {
            actualScale = scale
        }

        self.scale = scale
        self.scaledSize = CGSize(width: size.width * actualScale, height: size.height * actualScale)

        let settings = DeviceGraphicsContextSettings.shared
        self.bytesPerRow = settings.bytesPerRow(forWidth: Int(scaledSize.width))
        self.length = self.bytesPerRow * Int(scaledSize.height)

        self.bitmapInfo = settings.opaqueBitmapInfo

        self.bytes = malloc(length)!

        let ctx = CGContext(
            data: self.bytes,
             width: Int(self.scaledSize.width),
             height: Int(self.scaledSize.height),
             bitsPerComponent: settings.bitsPerComponent,
             bytesPerRow: self.bytesPerRow,
             space: settings.colorSpace,
             bitmapInfo: self.bitmapInfo.rawValue,
             releaseCallback: nil,
             releaseInfo: nil
         )

        self.context = ctx!

        self.context.scaleBy(x: actualScale, y: actualScale)

        if clear {
            memset(self.bytes, 0, self.length)
        }
        self.provider = CGDataProvider(dataInfo: bytes, data: bytes, size: length, releaseData: { bytes, _, _ in
            free(bytes)
        })
    }

    public func generateDisplayImage() -> CGImage? {
        if let provider = self.provider, let displayColorSpace = convertPixelsToDisplayColorSpace(source: self.bytes, destination: self.bytes, width: Int(scaledSize.width), height: Int(scaledSize.height), bytesPerRow: self.bytesPerRow) {
            return CGImage(width: Int(scaledSize.width), height: Int(scaledSize.height), bitsPerComponent: self.context.bitsPerComponent, bitsPerPixel: self.context.bitsPerPixel, bytesPerRow: self.context.bytesPerRow, space: displayColorSpace, bitmapInfo: self.context.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        return self.generateImage()
    }

    public func generateImage() -> CGImage? {
        if let image = CGImage(width: Int(scaledSize.width),
                               height: Int(scaledSize.height),
                               bitsPerComponent: self.context.bitsPerComponent,
                               bitsPerPixel: self.context.bitsPerPixel,
                               bytesPerRow: self.context.bytesPerRow,
                               space: self.context.colorSpace!,
                               bitmapInfo: self.context.bitmapInfo,
                               provider: provider!,
                               decode: nil,
                               shouldInterpolate: true,
                               intent: .defaultIntent) {
            return image
        } else {
            return nil
        }
    }

}
public enum ParsingError: Error {
    case Generic
}

public func readCGFloat(_ index: inout UnsafePointer<UInt8>, end: UnsafePointer<UInt8>, separator: UInt8) throws -> CGFloat {
    let begin = index
    var seenPoint = false
    while index <= end {
        let c = index.pointee
        index = index.successor()

        if c == 46 {
            if seenPoint {
                throw ParsingError.Generic
            } else {
                seenPoint = true
            }
        } else if c == separator {
            break
        } else if !((c >= 48 && c <= 57) || c == 45 || c == 101 || c == 69) {
            throw ParsingError.Generic
        }
    }

    if index == begin {
        throw ParsingError.Generic
    }

    if let value = NSString(bytes: UnsafeRawPointer(begin), length: index - begin, encoding: String.Encoding.utf8.rawValue)?.floatValue {
        return CGFloat(value)
    } else {
        throw ParsingError.Generic
    }
}
public func convertSvgPath(_ path: StaticString) throws -> CGPath {
    var index: UnsafePointer<UInt8> = path.utf8Start
    let end = path.utf8Start.advanced(by: path.utf8CodeUnitCount)
    var currentPoint = CGPoint()

    let result = CGMutablePath()

    while index < end {
        let c = index.pointee
        index = index.successor()

        if c == 77 {
            let x = try readCGFloat(&index, end: end, separator: 44)
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: y)
            result.move(to: currentPoint)
        } else if c == 76 {
            let x = try readCGFloat(&index, end: end, separator: 44)
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: y)
            result.addLine(to: currentPoint)
        } else if c == 72 {
            let x = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: currentPoint.y)
            result.addLine(to: currentPoint)
        } else if c == 86 {
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: currentPoint.x, y: y)
            result.addLine(to: currentPoint)
        } else if c == 67 {
            let x1 = try readCGFloat(&index, end: end, separator: 44)
            let y1 = try readCGFloat(&index, end: end, separator: 32)
            let x2 = try readCGFloat(&index, end: end, separator: 44)
            let y2 = try readCGFloat(&index, end: end, separator: 32)
            let x = try readCGFloat(&index, end: end, separator: 44)
            let y = try readCGFloat(&index, end: end, separator: 32)

            currentPoint = CGPoint(x: x, y: y)
            result.addCurve(to: currentPoint, control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        } else if c == 90 {
            if index != end && index.pointee != 32 {
                throw ParsingError.Generic
            }
        } else if c == 83 {
            if index != end && index.pointee != 32 {
                throw ParsingError.Generic
            }
        } else if c == 32 {
            continue
        } else {
            throw ParsingError.Generic
        }
    }

    return result
}
public func addAvatarBubblePath(context: CGContext, rect: CGRect) {
    if let path = try? convertSvgPath("M60,30.274903 C60,46.843446 46.568544,60.274904 30,60.274904 C13.431458,60.274904 0,46.843446 0,30.274903 C0,23.634797 2.158635,17.499547 5.810547,12.529785 L6.036133,12.226074 C6.921364,10.896042 7.367402,8.104698 5.548828,5.316895 C3.606939,2.340088 1.186019,0.979668 2.399414,0.470215 C3.148032,0.156204 7.572027,0.000065 10.764648,1.790527 C12.148517,2.56662 13.2296,3.342422 14.09224,4.039734 C14.42622,4.309704 14.892063,4.349773 15.265962,4.138523 C19.618079,1.679604 24.644722,0.274902 30,0.274902 C46.568544,0.274902 60,13.70636 60,30.274903 Z ") {
        let sx = rect.width / 60.0
        let sy = rect.height / 60.0
        var transform = CGAffineTransform(
            a: sx, b: 0.0,
            c: 0.0, d: -sy,
            tx: rect.minX,
            ty: rect.minY + rect.height
        )
        let transformedPath = path.copy(using: &transform)!
        context.addPath(transformedPath)
    }
}

public func roundImage(_ data:Data, _ s:NSSize, cornerRadius:CGFloat = -1, reversed:Bool = false, scale:CGFloat = 1.0, bubble: Bool = false) -> CGImage? {
    return autoreleasepool {
        let image:ProductionRemoteImageSource? = productionRemoteImageSourceCreateWithData(data as CFData, nil)

        let size = NSMakeSize(s.width * scale, s.height * scale)

        let context = DrawingContext(size: size, scale: 1)

        context.withContext { ctx in
            ctx.clear(size.bounds)
            if let img = image {
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
                    kCGImageSourceShouldCache: false
                ]
                let cimage = productionRemoteImageSourceCreateThumbnailAtIndex(img, 0, thumbOptions as CFDictionary)
                if let c = cimage {

                    if bubble {
                        let rect = CGRect(origin: CGPoint(), size: size)
                        ctx.translateBy(x: rect.midX, y: rect.midY)
                        ctx.scaleBy(x: 1.0, y: -1.0)
                        ctx.translateBy(x: -rect.midX, y: -rect.midY)
                        addAvatarBubblePath(context: ctx, rect: rect)
                        ctx.translateBy(x: rect.midX, y: rect.midY)
                        ctx.scaleBy(x: 1.0, y: -1.0)
                        ctx.translateBy(x: -rect.midX, y: -rect.midY)
                        ctx.clip()
                    } else {
                        if cornerRadius == -1 {
                            var startAngle: Float = Float(2 * Double.pi)
                            var endAngle: Float = 0.0
                            let radius:Float = Float(size.width/2.0)
                            let center = NSMakePoint(size.width/2.0, size.height/2.0)

                            startAngle = startAngle - Float(Double.pi / 2)
                            endAngle = endAngle - Float(Double.pi / 2)
                            ctx.addArc(center: center, radius: CGFloat(radius), startAngle: CGFloat(startAngle), endAngle: CGFloat(endAngle), clockwise: false)
                        } else if cornerRadius > 0 {
                            var cornerRadius = cornerRadius * System.backingScale
                            let minx:CGFloat = 0, midx = size.width/2.0, maxx = size.width
                            let miny:CGFloat = 0, midy = size.height/2.0, maxy = size.height

                            if size.width < 40, cornerRadius / 2 == size.width / 3 {
                                cornerRadius = size.width / 3
                            }

                            ctx.move(to: NSMakePoint(minx, midy))
                            ctx.addArc(tangent1End: NSMakePoint(minx, miny), tangent2End: NSMakePoint(midx, miny), radius: cornerRadius)
                            ctx.addArc(tangent1End: NSMakePoint(maxx, miny), tangent2End: NSMakePoint(maxx, midy), radius: cornerRadius)
                            ctx.addArc(tangent1End: NSMakePoint(maxx, maxy), tangent2End: NSMakePoint(midx, maxy), radius: cornerRadius)
                            ctx.addArc(tangent1End: NSMakePoint(minx, maxy), tangent2End: NSMakePoint(minx, midy), radius: cornerRadius)
                        }

                        if cornerRadius > 0 || cornerRadius == -1 {
                            ctx.closePath()
                            ctx.clip()
                        }
                    }

                    if reversed {
                        ctx.translateBy(x: size.width/2.0, y: size.height/2.0)
                        ctx.scaleBy(x: 1.0, y: -1.0)
                        ctx.translateBy(x: -(size.width/2.0), y: -(size.height/2.0))

                    }
                    ctx.interpolationQuality = .low
                    if s.width != s.height {
                        ctx.draw(c, in: size.bounds.focus(size.aspectFilled(c.systemSize.aspectFitted(size))))
                    } else {
                        ctx.draw(c, in: size.bounds)
                    }
                }
            }
        }
        return context.generateImage()
    }
}
private final class ImageRenderState {
    private var lock = os_unfair_lock()
    private var cancelled = false
    private var alreadyRendered: TransformImageArguments?

    init(alreadyRendered: TransformImageArguments?) {
        self.alreadyRendered = alreadyRendered
    }

    func takeRendered() -> (cancelled: Bool, alreadyRendered: TransformImageArguments?) {
        os_unfair_lock_lock(&lock)
        let result = (cancelled, alreadyRendered)
        alreadyRendered = nil
        os_unfair_lock_unlock(&lock)
        return result
    }

    func restoreRendered(_ value: TransformImageArguments) {
        os_unfair_lock_lock(&lock)
        let previous = alreadyRendered
        if !cancelled {
            alreadyRendered = value
        }
        os_unfair_lock_unlock(&lock)
        withExtendedLifetime(previous) {}
    }

    func cancel() {
        os_unfair_lock_lock(&lock)
        cancelled = true
        os_unfair_lock_unlock(&lock)
    }

    var isCancelled: Bool {
        os_unfair_lock_lock(&lock)
        let result = cancelled
        os_unfair_lock_unlock(&lock)
        return result
    }
}
public final class TransformImageResult {
    public let image: CGImage?
    public let highQuality: Bool
    public let sampleBuffer: CMSampleBuffer?
    public init(_ image: CGImage?, _ highQuality: Bool, _ sampleBuffer: CMSampleBuffer? = nil) {
        self.image = image
        self.sampleBuffer = sampleBuffer
        self.highQuality = highQuality
    }
    deinit {

    }
}
extension CGSize {
    func fitted(_ size: CGSize) -> CGSize {
        var fittedSize = self
        if fittedSize.width > size.width {
            fittedSize = CGSize(width: size.width, height: ceil((fittedSize.height * size.width / max(fittedSize.width, 1.0))))
        }
        if fittedSize.height > size.height {
            fittedSize = CGSize(width: ceil((fittedSize.width * size.height / max(fittedSize.height, 1.0))), height: size.height)
        }
        return fittedSize
    }
    func aspectFilled(_ size: CGSize) -> CGSize {
        let scale = max(size.width / max(1.0, self.width), size.height / max(1.0, self.height))
        return CGSize(width: ceil(self.width * scale), height: ceil(self.height * scale))
    }
    func aspectFitted(_ size: CGSize) -> CGSize {
        let scale = min(size.width / max(1.0, self.width), size.height / max(1.0, self.height))
        return CGSize(width: floor(self.width * scale), height: floor(self.height * scale))
    }
    var bounds: CGRect {
        return NSMakeRect(0, 0, width, height)
    }
}
extension CGRect {
    func focus(_ size:NSSize) -> NSRect {
        var x:CGFloat = 0
        var y:CGFloat = 0

        x = CGFloat(round((self.width - size.width)/2.0))
        y = CGFloat(round((self.height - size.height)/2.0))

        return NSMakeRect(x, y, size.width, size.height)
    }
}
extension CGImage {
    var systemSize:NSSize {
        return NSMakeSize(CGFloat(width) / scale, CGFloat(height) / scale)
    }
    var scale:CGFloat {
        return System.backingScale
    }
    var size: CGSize { CGSize(width: width, height: height) }
}
public final class ProductionRemoteImageSource {
    private let lock = NSLock()
    private var data: Data
    private var incremental: Bool
    private var generation: UInt64 = 0
    private var metadata: [Int: ImageDecodeResult] = [:]
    private var frameCount: Int?
    private var terminalFailure = false
    private let client: ImageDecodeClient

    public var hasTerminalFailure: Bool {
        lock.lock()
        let failed = terminalFailure
        let data = self.data
        lock.unlock()
        if failed { return true }
        return (data.count <= ImageDecodeLimits.maximumMainThreadLookupBytes || !Thread.isMainThread) && client.isPayloadPoisoned(data)
    }

    init(data: Data, incremental: Bool = false, client: ImageDecodeClient = CurrentProductionAdapter.client) {
        self.data = data
        self.incremental = incremental
        self.client = client
    }

    fileprivate func update(_ data: Data, complete: Bool) {
        lock.lock()
        if self.data != data { terminalFailure = false }
        self.data = data.count <= ImageDecodeLimits.maximumInputBytes ? data : Data()
        incremental = !complete
        generation &+= 1
        metadata.removeAll()
        frameCount = nil
        lock.unlock()
    }

    fileprivate func result(index: Int, options: CFDictionary?, thumbnail: Bool, probe: Bool) -> ImageDecodeResult? {
        guard index >= 0, !hasTerminalFailure else { return nil }
        lock.lock()
        if let frameCount = frameCount, index >= frameCount { lock.unlock(); return nil }
        if probe, let cached = metadata[index] {
            lock.unlock()
            return cached
        }
        let data = self.data
        let incremental = self.incremental
        let generation = self.generation
        lock.unlock()
        let dictionary = options as? [String: Any] ?? [:]
        var request = ImageDecodeOptions()
        if let value = dictionary[kCGImageSourceThumbnailMaxPixelSize as String] as? NSNumber {
            guard value.doubleValue.isFinite, value.doubleValue >= 1, value.doubleValue <= Double(ImageDecodeLimits.maximumSide) else { return nil }
            request.maxPixelSize = value.intValue
        }
        request.frameIndex = index
        request.thumbnail = thumbnail
        request.transform = thumbnail && (dictionary[kCGImageSourceCreateThumbnailWithTransform as String] as? NSNumber)?.boolValue == true
        request.incremental = incremental
        request.probeOnly = probe
        let outcome = client.decodeSynchronouslyWithStatus(data, options: request)
        lock.lock()
        defer { lock.unlock() }
        guard generation == self.generation else { return nil }
        switch outcome {
        case let .success(result):
            frameCount = result.frameCount
            if probe, metadata.count < 16 { metadata[index] = result }
            return result
        case .terminalFailure:
            terminalFailure = !incremental || client.isPayloadPoisoned(data)
            metadata.removeAll()
            return nil
        case .unavailable, .busy:
            return nil
        }
    }
}

public func productionRemoteImageSourceCreateWithData(_ data: CFData, _ options: CFDictionary?) -> ProductionRemoteImageSource? {
    let data = data as Data
    guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes else { return nil }
    return ProductionRemoteImageSource(data: data)
}

public func productionRemoteImageSourceCreateIncremental(_ options: CFDictionary?) -> ProductionRemoteImageSource {
    return ProductionRemoteImageSource(data: Data(), incremental: true)
}

public func productionRemoteImageSourceUpdateData(_ source: ProductionRemoteImageSource, _ data: CFData, _ complete: Bool) {
    source.update(data as Data, complete: complete)
}

public func productionRemoteImageSourceCreateImageAtIndex(_ source: ProductionRemoteImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    return source.result(index: index, options: options, thumbnail: false, probe: false)?.image
}

public func productionRemoteImageSourceCreateThumbnailAtIndex(_ source: ProductionRemoteImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    return source.result(index: index, options: options, thumbnail: true, probe: false)?.image
}

private func prefetchMediaImages(_ data: ImageRenderData, fittedSize: CGSize, scale: CGFloat, transform: Bool = false, includeThumbnail: Bool = true, client: ImageDecodeClient = CurrentProductionAdapter.client, completion: @escaping () -> Void) {
    var requests: [(Data, ImageDecodeOptions)] = []
    let maximum = max(fittedSize.width * scale, fittedSize.height * scale)
    if let fullSizeData = data.fullSizeData, maximum.isFinite, maximum >= 1, maximum <= CGFloat(ImageDecodeLimits.maximumSide) {
        requests.append((fullSizeData, ImageDecodeOptions(maxPixelSize: Int(maximum), transform: transform && data.fullSizeComplete, incremental: !data.fullSizeComplete)))
    }
    if includeThumbnail, let thumbnailData = data.thumbnailData {
        requests.append((thumbnailData, ImageDecodeOptions(maxPixelSize: 150, transform: false)))
    }
    client.prefetchBatch(requests, completion: completion)
}

public struct TransformImageArguments: Equatable {
    public static func == (lhs: TransformImageArguments, rhs: TransformImageArguments) -> Bool { lhs.imageSize == rhs.imageSize }
    let imageSize: CGSize
    var drawingSize: CGSize { imageSize }
    var boundingSize: CGSize { imageSize }
    var drawingRect: CGRect { CGRect(origin: .zero, size: imageSize) }
    fileprivate let resizeMode = ProductionResizeMode.none
}
private enum ProductionResizeMode { case none, blurBackground, fill(NSColor), fillTransparent, imageColor }
private struct ProductionColors { let background = NSColor.black; let transparentBackground = NSColor.clear }
private struct ProductionTheme { let colors = ProductionColors() }
private let theme = ProductionTheme()
private func telegramFastBlur(_ width: Int32, _ height: Int32, _ row: Int32, _ bytes: UnsafeMutableRawPointer) { preconditionFailure("fixture entered excluded blur branch") }
private func telegramFastBlurMore(_ width: Int32, _ height: Int32, _ row: Int32, _ bytes: UnsafeMutableRawPointer) { preconditionFailure("fixture entered excluded blur branch") }
private func addCorners(_ context: DrawingContext, arguments: TransformImageArguments, scale: CGFloat) {}
private func floorToScreenPixels(_ scale: CGFloat, _ value: CGFloat) -> CGFloat { floor(value * scale) / scale }
private func photo(_ data: ImageRenderData) -> ImageDataTransformation {
    let scale: CGFloat = 1
        return ImageDataTransformation(data: data, prepare: { arguments, data, completion in
            var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize)
            switch arguments.resizeMode {
            case .none:
                break
            default:
                fittedSize = fittedSize.fitted(arguments.imageSize)
            }
            prefetchMediaImages(data, fittedSize: fittedSize, scale: scale, completion: completion)
        }, execute: { arguments, data in
            let context = DrawingContext(size: arguments.drawingSize, scale:scale, clear: true)

            let fullSizeData = data.fullSizeData
            let thumbnailData = data.thumbnailData

            let drawingRect = arguments.drawingRect
            var fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize)
            switch arguments.resizeMode {
            case .none:
                break
            default:
                fittedSize = fittedSize.fitted(arguments.imageSize)
            }
            let fittedRect = CGRect(origin: CGPoint(x: floorToScreenPixels(System.backingScale, drawingRect.origin.x + floorToScreenPixels(scale, (drawingRect.size.width - fittedSize.width) / 2.0)), y: floorToScreenPixels(System.backingScale, drawingRect.origin.y + floorToScreenPixels(scale, (drawingRect.size.height - fittedSize.height) / 2.0))), size: fittedSize)

            var fullSizeImage: CGImage?
            if let fullSizeData = fullSizeData {
                if data.fullSizeComplete {
                    let options = NSMutableDictionary()
                    options.setValue(max(fittedSize.width * context.scale, fittedSize.height * context.scale) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                    options.setValue(false as NSNumber, forKey: kCGImageSourceShouldCache as String)

                    options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
                    if let imageSource = productionRemoteImageSourceCreateWithData(fullSizeData as CFData, nil), let image = productionRemoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) {
                        fullSizeImage = image
                    }

                } else {
                    let imageSource = productionRemoteImageSourceCreateIncremental(nil)
                    productionRemoteImageSourceUpdateData(imageSource, fullSizeData as CFData, data.fullSizeComplete)

                    let options = NSMutableDictionary()
                    options.setValue(max(fittedSize.width * context.scale, fittedSize.height * context.scale) as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
                    options[kCGImageSourceShouldCache as NSString] = false as NSNumber
                    if let image = productionRemoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) {
                        fullSizeImage = image
                    }
                }
            }

            let options = NSMutableDictionary()
            options.setValue(150 as NSNumber, forKey: kCGImageSourceThumbnailMaxPixelSize as String)
            options[kCGImageSourceShouldCache as NSString] = false as NSNumber
            options.setValue(true as NSNumber, forKey: kCGImageSourceCreateThumbnailFromImageAlways as String)
            var thumbnailImage: CGImage?
            if let thumbnailData = thumbnailData, let imageSource = productionRemoteImageSourceCreateWithData(thumbnailData as CFData, options), let image = productionRemoteImageSourceCreateThumbnailAtIndex(imageSource, 0, options) {
                thumbnailImage = image
            }

            let fullCoversBlurred: Bool
            if let fullSizeImage, data.fullSizeComplete {
                switch fullSizeImage.alphaInfo {
                case .none, .noneSkipFirst, .noneSkipLast:
                    fullCoversBlurred = true
                default:
                    fullCoversBlurred = false
                }
            } else {
                fullCoversBlurred = false
            }

            var blurredThumbnailImage: CGImage?
            if let thumbnailImage = thumbnailImage, !fullCoversBlurred {
                let thumbnailSize = CGSize(width: thumbnailImage.width, height: thumbnailImage.height)

                let initialThumbnailContextFittingSize = fittedSize.fitted(CGSize(width: 90.0, height: 90.0))

                let thumbnailContextSize = thumbnailSize.aspectFitted(initialThumbnailContextFittingSize)
                let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0)
                thumbnailContext.withFlippedContext { c in
                    c.draw(thumbnailImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
                }
                telegramFastBlurMore(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

                var thumbnailContextFittingSize = CGSize(width: floor(arguments.drawingSize.width * 0.5), height: floor(arguments.drawingSize.width * 0.5))
                if thumbnailContextFittingSize.width < 150.0 || thumbnailContextFittingSize.height < 150.0 {
                    thumbnailContextFittingSize = thumbnailContextFittingSize.aspectFilled(CGSize(width: 150.0, height: 150.0))
                }

                if thumbnailContextFittingSize.width > thumbnailContextSize.width {
                    let additionalContextSize = thumbnailContextFittingSize
                    let additionalBlurContext = DrawingContext(size: additionalContextSize, scale: 1.0)
                    additionalBlurContext.withFlippedContext { c in
                        c.interpolationQuality = .default
                        if let image = thumbnailContext.generateImage() {
                            c.draw(image, in: CGRect(origin: CGPoint(), size: additionalContextSize))
                        }
                    }
                    telegramFastBlur(Int32(additionalContextSize.width), Int32(additionalContextSize.height), Int32(additionalBlurContext.bytesPerRow), additionalBlurContext.bytes)
                    blurredThumbnailImage = additionalBlurContext.generateImage()
                } else {
                    blurredThumbnailImage = thumbnailContext.generateImage()
                }
            }

            context.withContext(isHighQuality: data.fullSizeComplete, { c in
                c.setBlendMode(.copy)
                if arguments.boundingSize != arguments.imageSize {
                    switch arguments.resizeMode {
                    case .blurBackground:
                        let blurSourceImage = thumbnailImage ?? fullSizeImage

                        if let fullSizeImage = blurSourceImage {
                            let thumbnailSize = CGSize(width: fullSizeImage.width, height: fullSizeImage.height)
                            let thumbnailContextSize = thumbnailSize.aspectFitted(CGSize(width: 74.0, height: 74.0))
                            let thumbnailContext = DrawingContext(size: thumbnailContextSize, scale: 1.0)
                            thumbnailContext.withFlippedContext { c in
                                c.interpolationQuality = .none
                                c.draw(fullSizeImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSize))
                            }

                            telegramFastBlurMore(Int32(thumbnailContextSize.width), Int32(thumbnailContextSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.bytes)

                            if let blurredImage = thumbnailContext.generateImage() {
                                let filledSize = thumbnailSize.aspectFilled(arguments.drawingRect.size)
                                c.interpolationQuality = .medium
                                c.draw(blurredImage, in: CGRect(origin: CGPoint(x: arguments.drawingRect.minX + (arguments.drawingRect.width - filledSize.width) / 2.0, y: arguments.drawingRect.minY + (arguments.drawingRect.height - filledSize.height) / 2.0), size: filledSize))
                                c.setBlendMode(.normal)
                                c.setFillColor(theme.colors.background.withAlphaComponent(0.5).cgColor)
                                c.fill(arguments.drawingRect)
                                c.setBlendMode(.copy)
                            }
                        } else {
                            c.fill(arguments.drawingRect)
                        }
                    case let .fill(color):
                        c.setFillColor(color.cgColor)
                        c.fill(arguments.drawingRect)
                    case .fillTransparent:
                        c.setFillColor(theme.colors.transparentBackground.cgColor)
                        c.fill(arguments.drawingRect)
                    case .none:
                        break
                    case .imageColor:
                        break
                    }
                }

                if let blurredThumbnailImage = blurredThumbnailImage, !fullCoversBlurred {
                    c.interpolationQuality = .low
                    c.draw(blurredThumbnailImage, in: fittedRect)
                    c.setBlendMode(.normal)
                }

                if let fullSizeImage = fullSizeImage {

                    c.interpolationQuality = data.fullSizeComplete ? .low : .medium
                    c.draw(fullSizeImage, in: fittedRect)
                }

            })

            addCorners(context, arguments: arguments, scale:scale)

            return context
        })
}

public enum CurrentProductionAdapter {
    static var client: ImageDecodeClient!
    private static let threadPool = ThreadPool(threadCount: 2, threadPriority: 0.3)
    private static let graphicsThreadPool = ThreadPool(threadCount: 5, threadPriority: 1)

    public static func configure(client: ImageDecodeClient, screenColorSpace: CGColorSpace?, backingScale: CGFloat) {
        precondition(Thread.isMainThread)
        self.client = client
        System.backingScale = backingScale
        setDisplayColorSpace(screenColorSpace)
    }

    public static func thumbnail(data: Data, width: Int, height: Int, completion: @escaping (CGImage?) -> Void) -> Disposable {
        let transformation = photo(ImageRenderData(nil, data, true))
        let arguments = TransformImageArguments(imageSize: CGSize(width: width, height: height))
        let signal = Signal<ImageDataTransformation, NoError>.single(transformation)
        let argumentsPromise = ValuePromise<TransformImageArguments>(ignoreRepeated: true)
        argumentsPromise.set(arguments)
        let alreadyRendered: TransformImageArguments? = nil
        let isProtected = false
        let synchronousLoad = false
        let combine = combineLatest(signal, argumentsPromise.get()) |> mapToSignal { data, arguments -> Signal<(ImageDataTransformation, TransformImageArguments), NoError> in
            guard let prepare = data.prepare else { return .single((data, arguments)) }
            return Signal { subscriber in
                prepare(arguments, data.data) {
                    subscriber.putNext((data, arguments))
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }

        let renderState = ImageRenderState(alreadyRendered: alreadyRendered)
        let render: (ImageDataTransformation, TransformImageArguments) -> TransformImageResult? = { data, arguments in
            let state = renderState.takeRendered()
            guard !state.cancelled else { return nil }
            if let rendered = state.alreadyRendered, rendered == arguments, data.data.fullSizeComplete {
                renderState.restoreRendered(rendered)
                return nil
            }
            let context = data.execute(arguments, data.data)
            guard context == nil || !renderState.isCancelled else { return nil }
            let image = context?.generateDisplayImage()
            if isProtected, image != nil, renderState.isCancelled {
                return nil
            }
            return TransformImageResult(image, context?.isHighQuality ?? false, nil)
        }
        let result = combine |> mapToQueue { data, arguments -> Signal<TransformImageResult?, NoError> in
            if synchronousLoad && Thread.isMainThread {
                let attempt = ImageDecodeCacheLookup.perform { render(data, arguments) }
                if !attempt.missed {
                    return .single(attempt.value)
                }
            }
            return .single((data, arguments)) |> deliverOn(threadPool) |> map { render($0, $1) }
        }

        let subscription = result.start(next: { completion($0?.image) })
        return ActionDisposable {
            renderState.cancel()
            subscription.dispose()
        }
    }

    public static func avatar(data: Data, side: Int, completion: @escaping (CGImage?) -> Void) -> Disposable {
        let prepared = Signal<Data, NoError> { subscriber in
            client.prefetchBatch([(data, ImageDecodeOptions(maxPixelSize: side, transform: false))]) {
                subscriber.putNext(data)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
        return (prepared |> mapToSignal { value -> Signal<Data, NoError> in
            return .single(value) |> deliverOn(graphicsThreadPool)
        } |> map { data in
            roundImage(data, CGSize(width: side, height: side), scale: 1).map(makeDisplayImage)
        }).start(next: completion)
    }

    public static func validateOutput(_ image: CGImage) {
        let settings = DeviceGraphicsContextSettings.shared
        let expected = displayColorConversion.with { $0?.colorSpace } ?? settings.colorSpace
        precondition(image.colorSpace.map { CFEqual($0, expected) } == true)
        precondition(image.bitsPerComponent == settings.bitsPerComponent && image.bitsPerPixel == settings.bitsPerPixel)
        precondition(image.bitmapInfo == settings.opaqueBitmapInfo)
        precondition(image.bytesPerRow == settings.bytesPerRow(forWidth: image.width))
    }
}

public extension CurrentProductionAdapter { static let sourceSHA256 = "d706ec278f5d99dd5e9341198231642d5199d9535f085a51fee3c5930acb9e4c" }
