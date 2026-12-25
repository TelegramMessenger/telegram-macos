import Foundation
import LoomCore
import LoomUI

final class EditableSpoilerPresentation {
    private static let document = EditableLoom.document("input.editable.spoiler")
    private static let batchSize = 128

    let view: LoomView
    private var runtime: LoomRuntime { view.runtime }
    private var layers: [EditableSpoilerLayer] = []
    init?() {
        guard let document = Self.document else { return nil }
        view = LoomView(document: document, trust: .app, rendersInitially: false)
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.backgroundToken = "clear"
        view.hostedLayers = { [weak self] element in
            let prefix = "spoiler-dust:"
            guard let self, element.style.image.hasPrefix(prefix), let index = Int(element.style.image.dropFirst(prefix.count)),
                  self.layers.indices.contains(index) else { return nil }
            return self.layers[index]
        }
    }

    func resize(_ frame: CGRect, color: LoomColor) {
        for layer in layers {
            layer.resize(frame.size, color: color)
        }
        if view.frame != frame { place(frame) }
    }

    private func place(_ frame: CGRect) {
        view.performPresentationUpdate {
            runtime.set("emitterCount", .int(layers.count))
            runtime.set("surfaceSize", .list([.double(frame.width), .double(frame.height)]))
            if view.frame != frame { view.frame = frame }
            view.updateNow()
        }
    }

    func update(spans: [[CGRect]], origin: CGPoint, frame: CGRect, color: LoomColor) {
        let previousCount = layers.count
        runtime.handle("reset")
        let position: [Value] = [.double(origin.x), .double(origin.y)]
        var count = 0
        var words: [CGRect] = []
        func appendLayer() {
            if !layers.indices.contains(count) {
                let layer = EditableSpoilerLayer()
                layer.setPlayable(false)
                layers.append(layer)
            }
            let rate = Float(runtime.value(of: "sealedRate")?.asDouble ?? 0)
            layers[count].update(size: frame.size, color: color, words: words, rate: rate)
            count += 1
            words = []
        }

        for span in spans {
            let shaped = batches(of: span).flatMap { batch -> [CGRect] in
                runtime.handle("shape", [.list(batch.map(Self.encode))] + position)
                return (runtime.value(of: "rects")?.asList ?? []).map(Self.decode)
            }
            runtime.handle("placeSpan")
            if runtime.value(of: "newEmitter")?.isTruthy == true { appendLayer() }
            words.append(contentsOf: shaped)
        }
        if !words.isEmpty {
            runtime.handle("finish")
            appendLayer()
        }
        layers.removeLast(layers.count - count)
        if previousCount != count || view.frame != frame { place(frame) }
    }

    func contains(_ point: CGPoint) -> Bool {
        let position: [Value] = [.double(point.x), .double(point.y)]
        return layers.contains { layer in
            batches(of: layer.words).contains { batch in
                runtime.handle("press", [.list(batch.map(Self.encode))] + position, directInput: true)
                return runtime.value(of: "hit")?.isTruthy == true
            }
        }
    }

    private func batches(of rects: [CGRect]) -> [ArraySlice<CGRect>] {
        stride(from: 0, to: rects.count, by: Self.batchSize).map { start in
            rects[start ..< min(start + Self.batchSize, rects.count)]
        }
    }

    private static func encode(_ rect: CGRect) -> Value {
        if rect.isNull { return .null }
        return .list([.double(Double(rect.minX)), .double(Double(rect.minY)), .double(Double(rect.width)), .double(Double(rect.height))])
    }

    private static func decode(_ value: Value) -> CGRect {
        guard let fields = value.asList, fields.count == 4,
              let x = fields[0].asFiniteDouble, let y = fields[1].asFiniteDouble,
              let width = fields[2].asFiniteDouble, let height = fields[3].asFiniteDouble else { return .null }
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

final class EditableSpoilerLayer: LoomLayerProvider {
    private let particles = SpoilerDust.make()
    var nativeContent: LoomHostLayer { particles }
    var playsMedia: Bool { true }
    func setPlayable(_ playable: Bool) { SpoilerDust.freeze(particles, !playable) }
    private(set) var words: [CGRect] = []
    private var size: CGSize?
    private(set) var color: LoomColor?
    private(set) var rate: Float = 0

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}

    func resize(_ size: CGSize, color: LoomColor) {
        update(size: size, color: color, words: words, rate: rate)
    }

    func update(size: CGSize, color: LoomColor, words: [CGRect], rate: Float) {
        guard self.size != size || self.color != color || self.words != words || self.rate != rate else { return }
        self.size = size
        self.color = color
        self.words = words
        self.rate = rate
        SpoilerDust.update(particles, rect: CGRect(origin: .zero, size: size), color: color, wordRects: words, birthRate: rate)
    }
}
