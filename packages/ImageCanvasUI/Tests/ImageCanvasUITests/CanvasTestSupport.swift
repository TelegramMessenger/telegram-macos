#if os(macOS)
@_exported import AppKit
@_exported import LoomAppKit
#else
@_exported import LoomSignalBridge
#endif
@_exported import Colors
@_exported import FoundationUtils
@_exported import PlatformServices
import LoomCore
import LoomUI
import Strings
import XCTest

#if os(macOS)
typealias CanvasBitmap = NSBitmapImageRep
typealias CanvasColor = NSColor
let canvasSRGB = CGColorSpace(name: CGColorSpace.sRGB)!

let canvasDecodesPictures = true
let canvasPhotoSpaces = [canvasSRGB, CGColorSpace(name: CGColorSpace.displayP3)!]

func canvasSnapshot(_ host: LoomLayerHost) -> LoomPixelImage? { LoomLayerSnapshot.image(of: host) }

func canvasSRGBColor(_ color: CanvasColor) -> CanvasColor? { color.usingColorSpace(.sRGB) }

func canvasSRGBComponents(_ color: [CGFloat], in space: CGColorSpace) throws -> [CGFloat] {
    try XCTUnwrap(CGColor(colorSpace: space, components: color + [1])?.converted(to: canvasSRGB, intent: .defaultIntent, options: nil)?.components)
}

func canvasBitmap(_ width: Int, _ height: Int, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), opaque: Bool = false, _ fills: [([CGFloat], CGRect)] = []) throws -> LoomPixelImage {
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue))
    for (color, rect) in fills {
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: color + [1])))
        context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    return try XCTUnwrap(context.makeImage())
}
#else
typealias Window = PortableWindow
let canvasSRGB = LoomRasterSpace.sRGB
func autoreleasepool<T>(invoking body: () throws -> T) rethrows -> T { try body() }

struct CanvasColor {
    let redComponent: CGFloat, greenComponent: CGFloat, blueComponent: CGFloat, alphaComponent: CGFloat
    var brightnessComponent: CGFloat { max(redComponent, greenComponent, blueComponent) }
}

final class CanvasBitmap {
    private let width: Int, height: Int, pixels: [UInt8]

    init(cgImage image: LoomPixelImage) {
        (width, height) = (image.width, image.height)
        pixels = PlatformImage(image).pixels.map { [UInt8]($0.premultipliedRGBA) } ?? []
    }

    func colorAt(x: Int, y: Int) -> CanvasColor? {
        let start = (y * width + x) * 4
        guard (0 ..< width).contains(x), (0 ..< height).contains(y), pixels.count >= start + 4 else { return nil }
        let alpha = CGFloat(pixels[start + 3]), color = pixels[start ..< start + 3].map { alpha == 0 ? 0 : min(1, CGFloat($0) / alpha) }
        return CanvasColor(redComponent: color[0], greenComponent: color[1], blueComponent: color[2], alphaComponent: alpha / 255)
    }
}

let canvasDecodesPictures = false
let canvasPhotoSpaces = [canvasSRGB]

func canvasSnapshot(_ host: LoomLayerHost) -> LoomPixelImage? { host.view.snapshotImage(scale: host.scale) }

func canvasSRGBColor(_ color: CanvasColor) -> CanvasColor? { color }

func canvasSRGBComponents(_ color: [CGFloat], in space: LoomColorSpace) throws -> [CGFloat] { color }

func canvasBitmap(_ width: Int, _ height: Int, space: LoomColorSpace = canvasSRGB, opaque: Bool = false, _ fills: [([CGFloat], CGRect)] = []) throws -> LoomPixelImage {
    var drawing = LoomPictureDrawing(size: CGSize(width: width, height: height), space: space, isOpaque: opaque)
    if opaque { drawing.fill(drawing.bounds, .black) }
    for (color, rect) in fills {
        drawing.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height), LoomColor(red: color[0], green: color[1], blue: color[2], alpha: 1))
    }
    return try XCTUnwrap(drawing.image())
}
#endif

func canvasEvent(_ kind: PlatformEventKind, at point: CGPoint = .zero, in window: Window? = nil, key: KeyboardKey? = nil, _ text: String = "") throws -> PlatformInputEvent {
    #if os(macOS)
    let number = window?.windowNumber ?? 0
    guard let key else {
        return try XCTUnwrap(NSEvent.mouseEvent(with: kind == .rightMouseDown ? .rightMouseDown : .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: point, modifierFlags: [], timestamp: 1, windowNumber: number, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: key.rawValue))
    #else
    return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, characters: text, charactersIgnoringModifiers: text, keyPress: key?.rawValue, modifiers: DesktopKeyModifiers([]), location: point)
    #endif
}

func canvasWindow(_ width: CGFloat, _ height: CGFloat) -> Window {
    #if os(macOS)
    let window = Window(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    return window
    #else
    return Window(size: CGSize(width: width, height: height))
    #endif
}

func canvasTextWidth(_ text: String, _ font: LoomFont, kern: CGFloat = 0) -> CGFloat {
    #if os(macOS)
    let attributes: [NSAttributedString.Key: Any] = kern == 0 ? [.font: font] : [.font: font, .kern: kern]
    return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), nil, nil, nil))
    #else
    return LoomCoreTextBackend.Label(text, font: font, kern: kern).line.metrics.width
    #endif
}

func skipWithoutCanvasPainter() throws {
    #if !os(macOS)
    guard LoomPictureBackends.current is LoomInkBackend, LoomView.makeSurface != nil else { throw XCTSkip("Nothing draws Loom documents in this process") }
    #endif
}
