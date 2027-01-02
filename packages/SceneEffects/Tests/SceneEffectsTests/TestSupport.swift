import Colors
import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import XCTest

struct StageTrack {
    let values: [Double]
    let times: [Double]?
    let duration: Double
    let start: Double
    let curve: String
}

#if canImport(AppKit)
import AppKit

typealias StageLayer = CALayer

extension CALayer {
    var stageTransform: CGAffineTransform { affineTransform() }
}

extension XCTestCase {
    func dissolveWindow(size: CGSize = CGSize(width: 16, height: 16), style: NSWindow.StyleMask = .borderless) throws -> (NSWindow, NSView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: true)
        let view = try XCTUnwrap(window.contentView)
        view.wantsLayer = true
        return (window, view)
    }
}

func dissolveImage(_ width: Int, _ height: Int, title: Int = 0) throws -> CGImage {
    let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(PlatformColor(0xff0000).cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(PlatformColor(0x0000ff).cgColor)
    context.fill(CGRect(x: 0, y: height - title, width: width, height: title))
    return try XCTUnwrap(context.makeImage())
}

extension LoomPageView {
    private func stageLayer(_ id: String) throws -> CALayer { try XCTUnwrap(element(id: id)?.renderObject as? CALayer, id) }

    func stageFrame(_ id: String) throws -> CGRect {
        let layer = try stageLayer(id)
        return layer.convert(layer.bounds, to: try XCTUnwrap(self.layer))
    }

    func stageOpacity(_ id: String) throws -> Double { Double(try stageLayer(id).opacity) }
    func stageScale(_ id: String) throws -> Double { try XCTUnwrap(stageLayer(id).value(forKeyPath: "transform.scale.x") as? NSNumber).doubleValue }
    func stageMoves(_ id: String) throws -> Bool { try stageLayer(id).animationKeys() != nil }

    func stageTrack(_ name: String, of id: String) throws -> StageTrack {
        let layer = try stageLayer(id), animation = try XCTUnwrap(layer.animation(forKey: "loom.kf." + name) as? CAKeyframeAnimation, name)
        let curves: [(CAMediaTimingFunctionName, String)] = [(.linear, "linear"), (.easeInEaseOut, "easeInOut")]
        return StageTrack(values: (animation.values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }, times: animation.keyTimes?.map(\.doubleValue),
                          duration: animation.duration, start: layer.convertTime(animation.beginTime, to: nil),
                          curve: curves.first { animation.timingFunctions?.first == CAMediaTimingFunction(name: $0.0) }?.1 ?? "")
    }
}
#else
import LoomSignalBridge

typealias StageLayer = SimpleLayer

extension SimpleLayer {
    var stageTransform: LoomTransform { affineTransform }
}

private final class StageSurface: LoomViewSurface {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private static let hiddenFrames = 3
    let session: LoomLayoutSession
    var inputCaptureHint: String?
    private var frames = 0

    init(_ request: LoomViewSurfaceRequest) {
        session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                    libraries: request.context.libraries, trust: request.trust)
    }

    func wear(_ theme: LoomTheme) {}
    func shownShaderFrames(of element: Element) -> Int {
        frames += 1
        return max(0, frames - Self.hiddenFrames)
    }
}

extension XCTestCase {
    func dissolveWindow(size: CGSize = CGSize(width: 16, height: 16)) throws -> (PortableWindow, LoomHostView) {
        LoomView.makeSurface = { StageSurface($0) }
        addTeardownBlock { LoomView.makeSurface = nil }
        let window = PortableWindow(size: size)
        return (window, window.root)
    }
}

func dissolveImage(_ width: Int, _ height: Int) throws -> LoomPixelImage {
    var drawing = LoomPictureDrawing(size: CGSize(width: width, height: height))
    drawing.fill(CGRect(x: 0, y: 0, width: width, height: height), PlatformColor(0xff0000).cgColor)
    return try XCTUnwrap(drawing.image())
}

extension LoomPageView {
    private func stageElement(_ id: String) throws -> Element { try XCTUnwrap(element(withId: id), id) }

    func stageFrame(_ id: String) throws -> CGRect { rect(of: try stageElement(id)) }
    func stageOpacity(_ id: String) throws -> Double { try stageElement(id).style.opacity }
    func stageScale(_ id: String) throws -> Double { Double(try stageElement(id).style.scale) }
    func stageMoves(_ id: String) throws -> Bool { try stageElement(id).style.keyframes != nil }

    func stageTrack(_ name: String, of id: String) throws -> StageTrack {
        let frames = try XCTUnwrap(stageElement(id).style.keyframes, id)
        let curve: String
        if case let .named(value) = frames.timing { curve = value } else { curve = "bezier" }
        return StageTrack(values: try XCTUnwrap(frames.values[name], name), times: frames.times, duration: frames.duration, start: try XCTUnwrap(frames.since ?? frames.restart.asDouble), curve: curve)
    }
}
#endif
