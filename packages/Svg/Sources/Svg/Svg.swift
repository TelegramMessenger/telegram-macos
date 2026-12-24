import Foundation
import SvgPlayback
#if os(macOS)
import PlatformRasterMac

typealias SvgCanvas = MacVectorCanvas
public typealias SvgImage = MacVectorCanvas.Image
public typealias SvgColor = MacVectorCanvas.Color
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

public func createPreparedSvgImage(_ data: Data, _ size: CGSize, _ backgroundColor: SvgColor?, _ scale: CGFloat) -> SvgImage? {
    let bytes = [UInt8](data)
    var playback = SvgPlayback(), command = SvgCommand()
    guard SvgReadCanvas(bytes, bytes.count, &playback) else { return nil }
    let picture = CGSize(width: Int(playback.width), height: Int(playback.height)), size = size == .zero ? picture : size
    guard let canvas = SvgCanvas(size: size, scale: scale) else { return nil }
    if let backgroundColor, backgroundColor.alpha != 0 { canvas.fill(CGRect(origin: .zero, size: size), backgroundColor) } else { canvas.clear(CGRect(origin: .zero, size: size)) }
    canvas.fill(picture, in: size)
    while playback.offset < bytes.count {
        guard SvgReadCommand(bytes, bytes.count, &playback, &command) else { return nil }
        func point(_ x: Float, _ y: Float) -> CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
        switch command.operation {
        case SvgFillStyle: canvas.setInk(white: 1, alpha: CGFloat(command.opacity) / 255, isStroke: false)
        case SvgStrokeStyle:
            canvas.setInk(white: 1, alpha: CGFloat(command.opacity) / 255, isStroke: true)
            canvas.setLine(width: CGFloat(command.lineWidth), miterLimit: CGFloat(command.miterLimit), cap: Int32(command.cap), join: Int32(command.join))
        case SvgBeginPath: canvas.beginPath()
        case SvgMove: canvas.move(to: point(command.x1, command.y1))
        case SvgLine: canvas.line(to: point(command.x1, command.y1))
        case SvgCurve: canvas.curve(point(command.x1, command.y1), point(command.x2, command.y2), to: point(command.x3, command.y3))
        case SvgClose: canvas.closePath()
        case SvgEvenOddFill: canvas.fillPath(isEvenOdd: true)
        case SvgFill: canvas.fillPath(isEvenOdd: false)
        case SvgStroke: canvas.strokePath()
        default: return nil
        }
    }
    return canvas.image()
}

public func prepareSvgImage(_ data: Data) -> Data? {
    guard let picture = SvgPicture(data), let width = Int32(exactly: picture.size.width.rounded(.towardZero)), let height = Int32(exactly: picture.size.height.rounded(.towardZero)) else { return nil }
    let recorder = SvgRecorder(width: width, height: height)
    picture.draw(on: recorder) { recorder.setInk(alpha: $0, isStroke: $1) }
    return Data(recorder.bytes)
}

public func svgSlotsDataFromSVG(_ data: Data, _ imageSize: CGSize) -> [String: Any]? {
    guard let picture = SvgPicture(data, needsSlots: true) else { return nil }
    let size = picture.size, scale = max(imageSize.width / max(1, size.width), imageSize.height / max(1, size.height))
    let x = (imageSize.width - size.width * scale) * 0.5, y = (imageSize.height - size.height * scale) * 0.5
    let slots: [[String: Any]] = picture.slots.enumerated().map { index, slot in
        let left = slot.origin.x * scale + x, right = (slot.origin.x + slot.size.width) * scale + x
        let top = imageSize.height - (slot.origin.y * scale + y), bottom = imageSize.height - ((slot.origin.y + slot.size.height) * scale + y)
        return ["i": index, "pixel": ["x": min(left, right), "y": min(top, bottom), "w": abs(right - left), "h": abs(bottom - top)].mapValues { Double($0) }]
    }
    return ["version": 1, "imageSize": ["w": Double(imageSize.width), "h": Double(imageSize.height)], "scale": Double(scale), "offset": ["x": Double(x), "y": Double(y)], "slots": slots, "neatSpot": picture.neatSlot]
}

private extension SvgCanvas {
    func fill(_ picture: CGSize, in size: CGSize) {
        let scale = max(size.width / max(1, picture.width), size.height / max(1, picture.height))
        self.scale(scale, scale)
        translate((size.width - (picture.width * scale).rounded(.down)) / (2 * scale), (size.height - (picture.height * scale).rounded(.down)) / (2 * scale))
    }
}
