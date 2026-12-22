import Foundation
import CoreGraphics
import LoomCore
import LoomUI

final class AIDuckChatBubbleHost {
    static let imagePrefix = "duck-member:"

    let view: LoomView
    let motion = AIDuckChatBubbleMotion()
    var passesThrough: (() -> Bool)?
    var isPaused = false {
        didSet {
            if isPaused != oldValue { publish() }
        }
    }

    private let images: Images
    private let core = AIDuckBubbleCore()

    init(document: Document, theme: LoomTheme, trust: LoomTrust, frame: CGRect) {
        let images = Images(), core = core
        self.images = images
        view = LoomView(document: document, theme: theme, initialState: ["chatSurface": .bool(true)], frame: frame,
                        images: AIDuckImages(prefix: Self.imagePrefix, image: { images.shown[$0] }),
                        layers: { $0.style.image == "bubble.core" ? core : nil }, trust: trust, startsSources: false)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.firstMouse = { _ in false }
        view.hostHitTest = { [weak self, weak view] point, _ in
            guard let self, let view, self.passesThrough?() != true, self.contains(view.convert(point, from: view.superview)) else { return nil }
            return view
        }
    }

    private final class Images {
        var shown: [String: CGImage] = [:]
        var names: [Int64: String] = [:]
        var revision = 0
    }

    var bounds: CGRect { view.bounds }

    func contains(_ point: CGPoint) -> Bool {
        return motion.contains(CGPoint(x: point.x, y: bounds.height - point.y))
    }

    func rise(_ rect: CGRect) -> CGRect {
        return CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    func setImage(_ image: CGImage?, for id: Int64) {
        let name = images.names[id]
        guard name.flatMap({ images.shown[$0] }) !== image else { return }
        if let name { images.shown[name] = nil }
        images.revision += 1
        images.names[id] = image == nil ? nil : "\(Self.imagePrefix)\(id):\(images.revision)"
        if let name = images.names[id] { images.shown[name] = image }
        publish()
    }

    func configure(key: [Int64], duckCenter: CGPoint, duckRadius: CGFloat, busy: Bool, tint: String) -> [Int64] {
        let hidden = key.count > 3 ? key.count - 2 : 0
        let members = hidden > 0 ? [key[0], key[1], AIDuckChatBubbleMotion.overflowId] : key
        motion.setOverflow(hidden)
        motion.configure(members: members, duckCenter: duckCenter, duckRadius: duckRadius, bounds: bounds, busy: busy)
        view.runtime.set("soapTint", .string(tint))
        publish()
        return members
    }

    func publish() {
        guard let frame = motion.frame(height: bounds.height, paused: isPaused, image: { images.names[$0] ?? "" }) else { return }
        view.handle("drawSoap", [frame.loomValue])
    }
}
