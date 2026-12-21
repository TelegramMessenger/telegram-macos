import AppKit
import QuartzCore
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext

struct ReactionPickerReveal {
    private static let document = try? LoomScreenSource.bundled(id: "entertainment.reactions.popup", bundle: .module).bundledDocument()
    static let duration = makeRuntime()?.value(of: "duration")?.asFiniteDouble ?? 0

    static func makeRuntime() -> LoomRuntime? {
        document.map { LoomRuntime(document: $0, trust: .app) }
    }

    static func rectValue(_ rect: CGRect) -> Value {
        ["x": .double(rect.minX), "y": .double(rect.minY), "width": .double(rect.width), "height": .double(rect.height)]
    }

    static func rect(_ value: Value?) -> CGRect? {
        guard case let .record(fields)? = value,
              let x = fields["x"]?.asFiniteDouble, let y = fields["y"]?.asFiniteDouble,
              let width = fields["width"]?.asFiniteDouble, let height = fields["height"]?.asFiniteDouble else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private let runtime: LoomRuntime
    let source: CGRect

    init?(source: CGRect, target: CGRect) {
        guard let runtime = Self.makeRuntime(),
              runtime.handle("startReveal", [Self.rectValue(source), Self.rectValue(target), .bool(false)]) else { return nil }
        self.runtime = runtime
        self.source = source
    }

    func frame(at elapsed: CFTimeInterval) -> CGRect? {
        guard runtime.handle("sample", [.double(elapsed)]) else { return nil }
        return Self.rect(runtime.value(of: "frame"))
    }

    static func makeMotion(_ context: any AccountContextProtocol) -> LoomEmbeddedScreen? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        return LoomEmbeddedScreen(.bundled(id: "entertainment.reactions.popup", bundle: .module), environment: environment, account: nil,
                                  frame: CGRect(x: 0, y: 0, width: 1, height: 1), automaticallyUpdatesAppearance: false,
                                  prefetchImages: false, rendersInitially: false)
    }

    static func screenFrame(of sticker: CALayer, in view: NSView) -> CGRect? {
        guard let window = view.window, let root = view.layer else { return nil }
        let rect = LoomLayerSnapshot.frame(of: sticker, relativeTo: root)
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    static func place(_ sticker: CALayer, into slot: CALayer, from start: CGRect) -> ReactionCarry {
        let container = CALayer()
        container.frame = slot.bounds
        slot.addSublayer(container)
        container.addSublayer(sticker)
        let end = container.bounds
        sticker.position = CGPoint(x: end.minX + end.width * sticker.anchorPoint.x, y: end.minY + end.height * sticker.anchorPoint.y)
        sticker.transform = CATransform3DMakeScale(end.width / sticker.bounds.width, end.height / sticker.bounds.height, 1)
        return ReactionCarry(layer: container, start: start, end: container.frame)
    }
}

struct ReactionCarry {
    let layer: CALayer
    let start: CGRect
    let end: CGRect
}
