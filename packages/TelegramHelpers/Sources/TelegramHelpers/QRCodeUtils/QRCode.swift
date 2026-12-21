import Cocoa
import CoreImage
import SwiftSignalKit
import LoomAppKit; import FoundationUtils

public struct QRCodeHooks {
    public let addCorners: (CGContext, TransformImageArguments, CGFloat) -> Void

    public init(
        addCorners: @escaping (CGContext, TransformImageArguments, CGFloat) -> Void = { _, _, _ in }
    ) {
        self.addCorners = addCorners
    }

    private static var _shared: QRCodeHooks?

    public static var shared: QRCodeHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("QRCodeHooks.install must be called before QRCodeUtils is used")
        return .placeholder
    }

    public static func install(_ hooks: QRCodeHooks) {
        assert(Thread.isMainThread, "QRCodeHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = QRCodeHooks()
}

public enum QrCodeIcon {
    case cutout
    case proxy
    case custom(CGImage?)
}

private func roundToContextPixels(_ value: CGFloat, scale: CGFloat) -> CGFloat {
    return round(value * scale) / scale
}

func qrCodeCutout(size: Int, dimensions: CGSize, scale: CGFloat) -> (Int, CGRect, CGFloat) {
    var cutoutSize = Int(round(CGFloat(size) * 0.297))
    if size == 39 {
        cutoutSize = 11
    } else if cutoutSize % 2 == 0 {
        cutoutSize += 1
    }
    cutoutSize = min(23, cutoutSize)
    
    let quadSize = floorToScreenPixels(scale, dimensions.width / CGFloat(size))
    let cutoutSide = quadSize * CGFloat(cutoutSize - 2)
    let cutoutRect = CGRect(x: floorToScreenPixels(scale, (dimensions.width - cutoutSide) / 2.0), y: floorToScreenPixels(scale, (dimensions.height - cutoutSide) / 2.0), width: cutoutSide, height: cutoutSide)
    
    return (cutoutSize, cutoutRect, quadSize)
}

public func qrCode(string: String, color: NSColor, backgroundColor: NSColor, icon: QrCodeIcon, ecl: String = "M") -> Signal<(Int, (TransformImageArguments) -> CGContext?), NoError> {
    let bitmap = Signal<(Data, Int, Int), NoError> { subscriber in
        if let data = string.data(using: .isoLatin1, allowLossyConversion: false), let filter = CIFilter(name: "CIQRCodeGenerator") {
            filter.setValue(data, forKey: "inputMessage")
            filter.setValue(ecl, forKey: "inputCorrectionLevel")
            
            if let output = filter.outputImage {
                let size = Int(output.extent.width)
                let paddedRowBytes: Int = 4 * size + 15
                let bytesPerRow: Int = paddedRowBytes & ~15
                let length = bytesPerRow * size
                let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue)
                
                guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: deviceColorSpace, bitmapInfo: bitmapInfo.rawValue) else {
                    return EmptyDisposable
                }

                let ciContext = CIContext(cgContext: context, options: [CIContextOption.useSoftwareRenderer : NSNumber(value: true)])
                let side = CGFloat(size)
                let bounds = CGRect(x: 0, y: 0, width: side, height: side)
                ciContext.draw(output, in: bounds, from: output.extent)

                guard let data = context.makeImage()?.dataProvider?.data as Data?, data.count >= length else {
                    return EmptyDisposable
                }
                subscriber.putNext((data, size, bytesPerRow))
            }
        }
        subscriber.putCompletion()
        return EmptyDisposable
    }
    return bitmap
        |> map { data, size, bytesPerRow in
            let pixels = [UInt8](data)
            let render: (TransformImageArguments) -> CGContext? = { arguments in
                let context = CGContext.bitmap(size: arguments.drawingSize, scale: arguments.scale, clear: true)
                
                let drawingRect = arguments.drawingRect
                let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
                let fittedRect = fittedSize.centered(in: drawingRect)

                let (cutoutSize, clipRect, side) = qrCodeCutout(size: size, dimensions: fittedSize, scale: arguments.scale)
                let padding: CGFloat = roundToContextPixels((arguments.drawingSize.width - CGFloat(side * CGFloat(size))) / 2.0, scale: arguments.scale)
                
                let cutoutStart = (size - cutoutSize) / 2
                let cutoutEnd = cutoutStart + cutoutSize - 1
                func valueAt(x: Int, y: Int) -> Bool {
                    if x >= 0 && x < size && y >= 0 && y < size {
                        if x > cutoutStart && x < cutoutEnd && y > cutoutStart && y < cutoutEnd {
                            return false
                        }
                        
                        let index = y * bytesPerRow + x * 4
                        return index < pixels.count && pixels[index] < 255
                    } else {
                        return false
                    }
                }
                
                let squareSize = CGSize(width: side, height: side)
                let tmpContext = CGContext.bitmap(size: CGSize(width: squareSize.width * 4.0, height: squareSize.height), scale: arguments.scale, clear: true)
                tmpContext.withContext { c in
                    c.setFillColor(backgroundColor.cgColor)
                    c.fill(CGRect(origin: CGPoint(), size: squareSize))
                    c.setFillColor(color.cgColor)
                    
                    let outerRadius = squareSize.width / 3.0
                    
                    c.addPath(CGPath(roundedRect: CGRect(origin: CGPoint(), size: squareSize), cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil))
                    c.fillPath()
                    
                    c.fill(CGRect(origin: CGPoint(x: squareSize.width * 2.0, y: 0.0), size: squareSize))
                    
                    c.fill(CGRect(origin: CGPoint(x: squareSize.width, y: 0.0), size: squareSize))
                    c.setFillColor(backgroundColor.cgColor)
                    
                    let innerRadius = squareSize.width / 4.0
                    c.addPath(CGPath(roundedRect: CGRect(origin: CGPoint(x: squareSize.width, y: 0.0), size: squareSize), cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
                    c.fillPath()
                    
                    c.fill(CGRect(origin: CGPoint(x: squareSize.width * 3.0, y: 0.0), size: squareSize))
                }
                
                guard let shapes = tmpContext.makeImage() else { return nil }
                let scale = tmpContext.scale
                let length = shapes.height
                let half = length / 2
                let quadrants: [(NSRectCorner, CGRect)] = [
                    (.topLeft, CGRect(x: 0, y: 0, width: half, height: half)),
                    (.topRight, CGRect(x: half, y: 0, width: length - half, height: half)),
                    (.bottomLeft, CGRect(x: 0, y: half, width: half, height: length - half)),
                    (.bottomRight, CGRect(x: half, y: half, width: length - half, height: length - half))
                ]
                let tiles = (0 ..< 4).map { index in
                    quadrants.map { shapes.cropping(to: $0.1.offsetBy(dx: CGFloat(index * length), dy: 0)) }
                }

                func drawAt(x: Int, y: Int, fill: Bool, corners: NSRectCorner) {
                    if !fill && corners.isEmpty { return }
                    let left = padding + CGFloat(x) * side
                    let top = context.size.height - padding - CGFloat(y) * side
                    for (index, quadrant) in quadrants.enumerated() {
                        let tile = (fill ? 0 : 1) + (corners.contains(quadrant.0) ? 0 : 2)
                        guard let image = tiles[tile][index] else { continue }
                        let rect = quadrant.1
                        context.draw(image, in: CGRect(x: left + rect.minX / scale, y: top - rect.maxY / scale, width: rect.width / scale, height: rect.height / scale))
                    }
                }

                context.withContext { c in
                    c.setFillColor(backgroundColor.cgColor)
                    c.fill(arguments.drawingRect)
                    
                    var markerSize: Int = 0
                    for i in 1 ..< size {
                        if !valueAt(x: i, y: 1) {
                            markerSize = i - 1
                            break
                        }
                    }
                    
                    let nearMarkerEnd = markerSize + 1
                    let farMarkerStart = size - markerSize - 2
                    for y in 0 ..< size {
                        for x in 0 ..< size {
                            if (y < nearMarkerEnd && (x < nearMarkerEnd || x > farMarkerStart)) || (y > farMarkerStart && x < nearMarkerEnd) {
                                continue
                            }
                            
                            var corners: NSRectCorner = []
                            if valueAt(x: x, y: y) {
                                corners = .all
                                if valueAt(x: x, y: y - 1) {
                                    corners.remove(.topLeft)
                                    corners.remove(.topRight)
                                }
                                if valueAt(x: x, y: y + 1) {
                                    corners.remove(.bottomLeft)
                                    corners.remove(.bottomRight)
                                }
                                if valueAt(x: x - 1, y: y) {
                                    corners.remove(.topLeft)
                                    corners.remove(.bottomLeft)
                                }
                                if valueAt(x: x + 1, y: y) {
                                    corners.remove(.topRight)
                                    corners.remove(.bottomRight)
                                }
                                drawAt(x: x, y: y, fill: true, corners: corners)
                            } else {
                                if valueAt(x: x - 1, y: y - 1) && valueAt(x: x - 1, y: y) && valueAt(x: x, y: y - 1) {
                                    corners.insert(.topLeft)
                                }
                                if valueAt(x: x + 1, y: y - 1) && valueAt(x: x + 1, y: y) && valueAt(x: x, y: y - 1) {
                                    corners.insert(.topRight)
                                }
                                if valueAt(x: x - 1, y: y + 1) && valueAt(x: x - 1, y: y) && valueAt(x: x, y: y + 1) {
                                    corners.insert(.bottomLeft)
                                }
                                if valueAt(x: x + 1, y: y + 1) && valueAt(x: x + 1, y: y) && valueAt(x: x, y: y + 1) {
                                    corners.insert(.bottomRight)
                                }
                                drawAt(x: x, y: y, fill: false, corners: corners)
                            }
                        }
                    }
                    
                    c.translateBy(x: padding, y: padding)
                   

                    c.setLineWidth(squareSize.width)
                    c.setStrokeColor(color.cgColor)
                    c.setFillColor(color.cgColor)
                    
                    let markerSide = floorToScreenPixels(arguments.scale, CGFloat(markerSize - 1) * squareSize.width * 1.05)
                    
                    func drawMarker(x: CGFloat, y: CGFloat) {
                        c.addPath(CGPath(roundedRect: CGRect(x: x + squareSize.width / 2.0, y: y + squareSize.width / 2.0, width: markerSide, height: markerSide), cornerWidth: markerSide / 3.5, cornerHeight: markerSide / 3.5, transform: nil))
                        c.strokePath()
                        
                        let dotSide = markerSide - squareSize.width * 3.0
                        c.addPath(CGPath(roundedRect: CGRect(x: x + squareSize.width * 2.0, y: y + squareSize.height * 2.0, width: dotSide, height: dotSide), cornerWidth: dotSide / 3.5, cornerHeight: dotSide / 3.5, transform: nil))
                        c.fillPath()
                    }
                    
                    drawMarker(x: squareSize.width, y: squareSize.height)
                    drawMarker(x: CGFloat(size - 2) * squareSize.width - markerSide, y: CGFloat(size - 2) * squareSize.height - markerSide)
                    drawMarker(x: squareSize.width, y: CGFloat(size - 2) * squareSize.height - markerSide)
                    
                    c.translateBy(x: -padding, y: -padding)
                    
                    switch icon {
                    case .proxy:
                        let iconScale = clipRect.size.width * 0.01111
                        let iconSize = CGSize(width: 65.0 * iconScale, height: 79.0 * iconScale)
                        c.translateBy(x: fittedRect.midX - iconSize.width / 2, y: fittedRect.midY + iconSize.height / 2)
                        c.scaleBy(x: iconScale, y: -iconScale)
                        let layers: [(NSColor, StaticString)] = [
                            (color, "M0.0,40 C0,20.3664202 20.1230605,0.0 32.5,0.0 C44.8769395,0.0 65,20.3664202 65,40 C65,47.217934 65,55.5505326 65,64.9977957 L32.5,79 L0.0,64.9977957 C0.0,55.0825772 0.0,46.7499786 0.0,40 Z"),
                            (backgroundColor, "M7.03608247,43.556701 L18.9836689,32.8350515 L32.5,39.871134 L45.8888139,32.8350515 L57.9639175,43.556701 L57.9639175,60.0 L32.5,71.0 L7.03608247,60.0 Z"),
                            (color, "M24.1237113,50.5927835 L40.8762887,50.5927835 L40.8762887,60.9793814 L32.5,64.0928525 L24.1237113,60.9793814 Z"),
                        ]
                        for (fill, data) in layers {
                            guard let shape = LoomEffects.vectorPath(data) else { continue }
                            c.setFillColor(fill.cgColor)
                            c.addPath(shape)
                            c.fillPath()
                        }
                    case let .custom(image):
                        if let image {
                            c.draw(image, in: image.size.aspectFitted(NSMakeSize(clipRect.width - 3, clipRect.height - 3)).centered(around: fittedRect.center))
                        }
                    case .cutout:
                        break
                    }
                }
                QRCodeHooks.shared.addCorners(context, arguments, arguments.scale)
                
                return context
            }
            return (size, render)
        }
}

private struct NSRectCorner: OptionSet {
    let rawValue: UInt

    static let topLeft = NSRectCorner(rawValue: 1 << 0)
    static let topRight = NSRectCorner(rawValue: 1 << 1)
    static let bottomLeft = NSRectCorner(rawValue: 1 << 2)
    static let bottomRight = NSRectCorner(rawValue: 1 << 3)
    static var all: NSRectCorner {
        return [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }
}
