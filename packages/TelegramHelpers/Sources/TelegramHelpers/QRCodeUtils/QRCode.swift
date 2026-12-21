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

    var geometryChoice: QRCodeIconChoice {
        switch self {
        case .cutout: return .cutout
        case .proxy: return .proxy
        case .custom: return .custom
        }
    }
}

private extension QRCodeRect {
    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

func qrCodeCutout(size: Int, dimensions: CGSize, scale: CGFloat) -> (Int, CGRect, CGFloat) {
    let cutout = QRCodeGeometry.cutout(
        size: size,
        dimensions: QRCodeSize(width: Double(dimensions.width), height: Double(dimensions.height)),
        scale: Double(scale)
    )
    return (cutout.moduleCount, cutout.rect.cgRect, CGFloat(cutout.moduleSize))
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
            let matrix = QRCodeMatrix(size: size, bytesPerRow: bytesPerRow, pixels: pixels)
            let render: (TransformImageArguments) -> CGContext? = { arguments in
                guard let matrix else { return nil }
                let drawingRect = arguments.drawingRect
                let fittedSize = arguments.imageSize.aspectFilled(arguments.boundingSize).fitted(arguments.imageSize)
                let fittedRect = fittedSize.centered(in: drawingRect)

                guard let geometry = QRCodeGeometry.build(
                    matrix: matrix,
                    drawingSize: QRCodeSize(width: Double(arguments.drawingSize.width), height: Double(arguments.drawingSize.height)),
                    fittedSize: QRCodeSize(width: Double(fittedSize.width), height: Double(fittedSize.height)),
                    scale: Double(arguments.scale),
                    icon: icon.geometryChoice
                ) else {
                    return nil
                }

                let context = CGContext.bitmap(size: arguments.drawingSize, scale: arguments.scale, clear: true)
                let side = CGFloat(geometry.moduleSize)
                let padding = CGFloat(geometry.padding)
                let clipRect = geometry.cutoutRect?.cgRect ?? .zero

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
                let quadrants: [(QRCodeCorners, CGRect)] = [
                    (.topLeft, CGRect(x: 0, y: 0, width: half, height: half)),
                    (.topRight, CGRect(x: half, y: 0, width: length - half, height: half)),
                    (.bottomLeft, CGRect(x: 0, y: half, width: half, height: length - half)),
                    (.bottomRight, CGRect(x: half, y: half, width: length - half, height: length - half))
                ]
                let tiles = (0 ..< 4).map { index in
                    quadrants.map { shapes.cropping(to: $0.1.offsetBy(dx: CGFloat(index * length), dy: 0)) }
                }

                func drawAt(x: Int, y: Int, fill: Bool, corners: QRCodeCorners) {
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
                    
                    for cell in geometry.cells {
                        drawAt(x: cell.x, y: cell.y, fill: cell.isFilled, corners: cell.corners)
                    }

                    c.setStrokeColor(color.cgColor)
                    c.setFillColor(color.cgColor)
                    for marker in geometry.markers {
                        c.setLineWidth(CGFloat(marker.lineWidth))
                        c.addPath(CGPath(roundedRect: marker.outerRect.cgRect, cornerWidth: CGFloat(marker.outerCornerRadius), cornerHeight: CGFloat(marker.outerCornerRadius), transform: nil))
                        c.strokePath()
                        c.addPath(CGPath(roundedRect: marker.innerRect.cgRect, cornerWidth: CGFloat(marker.innerCornerRadius), cornerHeight: CGFloat(marker.innerCornerRadius), transform: nil))
                        c.fillPath()
                    }
                    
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
