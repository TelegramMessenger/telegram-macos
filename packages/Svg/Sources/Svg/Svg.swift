import Foundation
#if canImport(PlatformRasterMac)
import PlatformRasterMac

public typealias SvgImage = MacRaster.Image
public typealias SvgColor = MacRaster.Color

private func svgColorRGBA(_ color: SvgColor) -> (Float, Float, Float, Float) { MacRaster.rgba(color) }
private func svgMakeImage(width: Int, height: Int, bgra: [UInt8]) -> SvgImage? { MacRaster.image(width: width, height: height, bgra: bgra) }
private func svgSlotPixels(_ slot: SvgSlotImage) -> (width: Int, height: Int, isPattern: Bool, pixels: [UInt8])? {
    MacRaster.bgra(of: slot.image).map { ($0.width, $0.height, slot.isPattern, $0.pixels) }
}
#else
public typealias SvgImage = SvgRasterImage
public typealias SvgColor = SvgRasterColor

private func svgColorRGBA(_ color: SvgColor) -> (Float, Float, Float, Float) {
    (Float(color.red), Float(color.green), Float(color.blue), Float(color.alpha))
}
private func svgMakeImage(width: Int, height: Int, bgra: [UInt8]) -> SvgImage? {
    SvgRasterImage(width: width, height: height, bytesPerRow: width * 4, pixels: bgra)
}
private func svgSlotPixels(_ slot: SvgSlotImage) -> (width: Int, height: Int, isPattern: Bool, pixels: [UInt8])? {
    let image = slot.image
    let rowBytes = image.width * 4
    if image.bytesPerRow == rowBytes, image.pixels.count == rowBytes * image.height {
        return (image.width, image.height, slot.isPattern, image.pixels)
    }
    var packed: [UInt8] = []
    packed.reserveCapacity(rowBytes * image.height)
    for row in 0 ..< image.height {
        let start = row * image.bytesPerRow
        packed.append(contentsOf: image.pixels[start ..< start + rowBytes])
    }
    return (image.width, image.height, slot.isPattern, packed)
}
#endif

public struct SvgRasterImage {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard (1 ... 65536).contains(width), (1 ... 65536).contains(height), (width * 4 ... 1 << 24).contains(bytesPerRow) else { return nil }
        let needed = bytesPerRow.multipliedReportingOverflow(by: height)
        guard !needed.overflow, pixels.count >= needed.partialValue else { return nil }
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }
}

public struct SvgRasterColor {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
    let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public typealias SvgPictureReader = (_ file: Data, _ allows: (_ pixels: Int) -> Bool) -> SvgRasterImage?

public struct SvgSlotImage {
    let image: SvgImage
    let isPattern: Bool

    public init(_ image: SvgImage, isPattern: Bool) {
        self.image = image
        self.isPattern = isPattern
    }
}

public func SvgSetWorkingMemoryLimit(_ bytes: UInt) { SvgWorkingMemory.install(limit: Int(clamping: bytes)) }

public func SvgWorkingMemoryLimitExceeded() -> Bool { SvgWorkingMemory.current.isExceeded }

public func createSvgImageNano(_ data: Data, _ size: CGSize, _ slotImages: [SvgSlotImage]?) -> SvgImage? {
    createSvgImageNanoAtScale(data, size, slotImages, 1)
}

public func createSvgImageNanoAtScale(_ data: Data, _ size: CGSize, _ slotImages: [SvgSlotImage]?, _ canvasScale: CGFloat) -> SvgImage? {
    renderSvgNano(data, size, slotImages, canvasScale)?.image
}

func renderSvgNano(_ data: Data, _ size: CGSize, _ slotImages: [SvgSlotImage]?, _ canvasScale: CGFloat, mostWork: Int = 1 << 24) -> (image: SvgImage, work: Int)? {
    let slots = slotImages?.compactMap(svgSlotPixels) ?? []
    guard let rendered = SvgPicture.render(data, size: size, scale: canvasScale, hidesSlots: true, isUpright: true, usePictureSizeWhenZero: false, background: nil, foreground: nil, slotImages: slots, mostWork: mostWork),
          let image = svgMakeImage(width: rendered.width, height: rendered.height, bgra: rendered.pixels) else { return nil }
    return (image, rendered.work)
}

public func createSvgImage(_ data: Data, _ size: CGSize, _ backgroundColor: SvgColor?, _ foregroundColor: SvgColor?, _ canvasScale: CGFloat, _ opaque: Bool) -> SvgImage? {
    renderSvgImage(data, size, backgroundColor, foregroundColor, canvasScale)?.image
}

func renderSvgImage(_ data: Data, _ size: CGSize, _ backgroundColor: SvgColor?, _ foregroundColor: SvgColor?, _ canvasScale: CGFloat, mostWork: Int = 1 << 24) -> (image: SvgImage, work: Int)? {
    let bg = backgroundColor.map(svgColorRGBA)
    let fg = foregroundColor.map { color in
        let parts = svgColorRGBA(color)
        return (parts.0, parts.1, parts.2)
    }
    guard let rendered = SvgPicture.render(data, size: size, scale: canvasScale, hidesSlots: false, isUpright: false, usePictureSizeWhenZero: true, background: bg, foreground: fg, slotImages: [], mostWork: mostWork),
          let image = svgMakeImage(width: rendered.width, height: rendered.height, bgra: rendered.pixels) else { return nil }
    return (image, rendered.work)
}

public func validatePreparedSvg(_ data: Data, dimensions: (Int, Int) -> Bool) -> Bool {
    SvgPicture.validatePrepared(data, dimensions: dimensions)
}

public func createPreparedSvgImage(_ data: Data, _ size: CGSize, _ backgroundColor: SvgColor?, _ scale: CGFloat) -> SvgImage? {
    let bg = backgroundColor.map(svgColorRGBA)
    guard let rendered = SvgPicture.render(data, size: size, scale: scale, hidesSlots: false, isUpright: false, usePictureSizeWhenZero: true, background: bg, foreground: nil, slotImages: [], mostWork: 1 << 24, isPrepared: true),
          let image = svgMakeImage(width: rendered.width, height: rendered.height, bgra: rendered.pixels) else { return nil }
    return image
}

public func prepareSvgImage(_ data: Data) -> Data? {
    SvgPicture.prepare(data)
}

public func svgSlotsDataFromSVG(_ data: Data, _ imageSize: CGSize) -> [String: Any]? {
    SvgPicture.slotsData(data, imageSize)
}
