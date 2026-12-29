import Foundation
import SvgPlayback
#if canImport(PlatformRasterMac)
import PlatformRasterMac

typealias SvgCanvas = MacVectorCanvas
public typealias SvgImage = MacVectorCanvas.Image
public typealias SvgColor = MacVectorCanvas.Color

private func svgColorRGBA(_ color: SvgColor) -> (Float, Float, Float, Float) { MacVectorCanvas.rgba(color) }
private func svgMakeImage(width: Int, height: Int, bgra: [UInt8]) -> SvgImage? { MacVectorCanvas.image(width: width, height: height, bgra: bgra) }
private func svgSlotPixels(_ slot: SvgSlotImage) -> (width: Int, height: Int, isPattern: Bool, pixels: [UInt8])? {
    MacVectorCanvas.bgra(of: slot.image).map { ($0.width, $0.height, slot.isPattern, $0.pixels) }
}
#else
typealias SvgCanvas = SvgRasterCanvas
public typealias SvgImage = SvgRasterImage
public typealias SvgColor = SvgRasterColor

private func svgColorRGBA(_ color: SvgColor) -> (Float, Float, Float, Float) {
    (Float(color.red), Float(color.green), Float(color.blue), Float(color.alpha))
}
private func svgMakeImage(width: Int, height: Int, bgra: [UInt8]) -> SvgImage? {
    SvgRasterImage(width: width, height: height, bytesPerRow: width * 4, pixels: bgra)
}
private func svgSlotPixels(_ slot: SvgSlotImage) -> (width: Int, height: Int, isPattern: Bool, pixels: [UInt8])? {
    let image = slot.image, rowBytes = image.width * 4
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

public struct SvgSlotImage {
    let image: SvgImage
    let isPattern: Bool

    public init(_ image: SvgImage, isPattern: Bool) { (self.image, self.isPattern) = (image, isPattern) }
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
    let fg = foregroundColor.map { let c = svgColorRGBA($0); return (c.0, c.1, c.2) }
    guard let rendered = SvgPicture.render(data, size: size, scale: canvasScale, hidesSlots: false, isUpright: false, usePictureSizeWhenZero: true, background: bg, foreground: fg, slotImages: [], mostWork: mostWork),
          let image = svgMakeImage(width: rendered.width, height: rendered.height, bgra: rendered.pixels) else { return nil }
    return (image, rendered.work)
}

public func validatePreparedSvg(_ data: Data, dimensions: (Int, Int) -> Bool) -> Bool {
    SvgPlayback.validate(data, dimensions: dimensions)
}

public func createPreparedSvgImage(_ data: Data, _ size: CGSize, _ backgroundColor: SvgColor?, _ scale: CGFloat) -> SvgImage? {
    guard var playback = SvgPlayback(data) else { return nil }
    let picture = CGSize(width: playback.width, height: playback.height), size = size == .zero ? picture : size
    guard let canvas = SvgCanvas(size: size, scale: scale) else { return nil }
    if let backgroundColor, backgroundColor.alpha != 0 { canvas.fill(CGRect(origin: .zero, size: size), backgroundColor) } else { canvas.clear(CGRect(origin: .zero, size: size)) }
    canvas.fill(picture, in: size)
    func point(_ x: Float, _ y: Float) -> CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
    while !playback.isAtEnd {
        guard let command = playback.next() else { return nil }
        switch command {
        case let .fillStyle(opacity): canvas.setInk(white: 1, alpha: CGFloat(opacity) / 255, isStroke: false)
        case let .strokeStyle(opacity, miter, width, cap, join):
            canvas.setInk(white: 1, alpha: CGFloat(opacity) / 255, isStroke: true)
            canvas.setLine(width: CGFloat(width), miterLimit: CGFloat(miter), cap: Int32(cap), join: Int32(join))
        case .beginPath: canvas.beginPath()
        case let .move(x, y): canvas.move(to: point(x, y))
        case let .line(x, y): canvas.line(to: point(x, y))
        case let .curve(x1, y1, x2, y2, x3, y3): canvas.curve(point(x1, y1), point(x2, y2), to: point(x3, y3))
        case .close: canvas.closePath()
        case .evenOddFill: canvas.fillPath(isEvenOdd: true)
        case .fill: canvas.fillPath(isEvenOdd: false)
        case .stroke: canvas.strokePath()
        }
    }
    return canvas.image()
}

public func prepareSvgImage(_ data: Data) -> Data? {
    SvgPicture.prepare(data)
}

public func svgSlotsDataFromSVG(_ data: Data, _ imageSize: CGSize) -> [String: Any]? {
    SvgPicture.slotsData(data, imageSize)
}

private extension SvgCanvas {
    func fill(_ picture: CGSize, in size: CGSize) {
        let scale = max(size.width / max(1, picture.width), size.height / max(1, picture.height))
        self.scale(scale, scale)
        translate((size.width - (picture.width * scale).rounded(.down)) / (2 * scale), (size.height - (picture.height * scale).rounded(.down)) / (2 * scale))
    }
}
