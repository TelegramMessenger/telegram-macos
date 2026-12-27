import Foundation
import SvgPlayback
#if canImport(PlatformRasterMac)
import PlatformRasterMac

typealias SvgCanvas = MacVectorCanvas
public typealias SvgImage = MacVectorCanvas.Image
public typealias SvgColor = MacVectorCanvas.Color
#else
typealias SvgCanvas = SvgRasterCanvas
public typealias SvgImage = SvgRasterImage
public typealias SvgColor = SvgRasterColor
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
    guard let picture = SvgPicture(data, hidesSlots: true), let canvas = SvgCanvas(size: size, scale: canvasScale) else { return nil }
    canvas.translate(0, size.height)
    canvas.scale(1, -1)
    canvas.clear(CGRect(origin: .zero, size: size))
    canvas.fill(picture.size, in: size)
    picture.draw(on: canvas) { canvas.setInk(white: 0, alpha: $0, isStroke: $1) }
    if let slotImages, !slotImages.isEmpty {
        let neat = picture.neatSlot
        for (index, slot) in picture.slots.enumerated() where index != neat {
            guard let item = slotImages.randomElement() else { continue }
            canvas.stamp(item.image, in: slot, angle: CGFloat.pi * CGFloat(Int.random(in: -3000 ... 3000)) / 18000, isPattern: item.isPattern)
        }
    }
    return canvas.image()
}

public func createSvgImage(_ data: Data, _ size: CGSize, _ backgroundColor: SvgColor?, _ foregroundColor: SvgColor?, _ canvasScale: CGFloat, _ opaque: Bool) -> SvgImage? {
    guard let picture = SvgPicture(data) else { return nil }
    let size = size == .zero ? picture.size : size
    guard let canvas = SvgCanvas(size: size, scale: canvasScale) else { return nil }
    if let backgroundColor { canvas.fill(CGRect(origin: .zero, size: size), backgroundColor) }
    canvas.fill(picture.size, in: size)
    picture.draw(on: canvas) { canvas.setInk(foregroundColor, alpha: $0, isStroke: $1) }
    return canvas.image()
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
