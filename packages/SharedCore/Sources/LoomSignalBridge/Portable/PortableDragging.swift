import Foundation
import LoomApp; import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import Strings

final class PortableDropTarget {
    private static var all: [Weak] = []
    private struct Weak { weak var target: PortableDropTarget? }

    private weak var view: LoomView?
    let handler: PlatformDropHandler

    init(_ handler: PlatformDropHandler, on view: LoomView) {
        (self.handler, self.view) = (handler, view)
        Self.all.removeAll { $0.target == nil }
        Self.all.append(Weak(target: self))
    }

    static func find(at point: CGPoint, in window: LoomViewWindow, offering type: PlatformPasteboardType) -> PortableDropTarget? {
        all.reversed().lazy.compactMap(\.target).first { target in
            guard let view = target.view, view.window === window, target.handler.dropTypes.contains(type) else { return false }
            return view.visibleRect.contains(view.convert(point, from: nil))
        }
    }
}

final class PortableDrag {
    private static var serial = 0
    private weak var owner: AnyObject?
    private weak var window: LoomViewWindow?
    private let type: PlatformPasteboardType, pasteboard = MemoryPasteboard(), sequence: Int, offset: CGPoint, size: CGSize
    private let moved: (CGPoint) -> Void
    private var ended: ((CGPoint, CGRect?) -> Void)?
    private var picture: PortableFloatingPicture?
    private var target: PortableDropTarget?
    private var monitor: LoomEventMonitor?

    init?(_ token: String, _ type: PlatformPasteboardType, from view: LoomView, owner: AnyObject, at start: CGPoint, frame: CGRect, image: LoomPixelImage, size: CGSize,
          moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) {
        guard let window = view.window else { return nil }
        Self.serial += 1
        let origin = view.convert(frame.origin, to: nil)
        (self.owner, self.window, self.type, self.sequence, self.size) = (owner, window, type, Self.serial, size)
        (self.moved, self.ended, offset) = (moved, ended, CGPoint(x: origin.x - start.x, y: origin.y - start.y))
        pasteboard.clearContents()
        pasteboard.setString(token, forType: type)
        picture = PortableFloatingPicture(image, frame: place(at: window.convertPoint(toScreen: start)), in: window)
        monitor = LoomView.input.monitor([.primaryDragged, .primaryUp, .keyDown]) { [weak self] in self?.follow($0) == true }
    }

    private func drop(at point: CGPoint) -> PlatformDrop { PlatformDrop(source: owner, sequence: sequence, location: point, allowsCopy: true, pasteboard: pasteboard) }

    private func follow(_ event: LoomInputEvent) -> Bool {
        guard ended != nil, let window, event.eventWindow === window else { return false }
        let point = event.locationInWindow, screen = window.convertPoint(toScreen: point)
        switch event.eventKind {
        case .primaryDragged:
            picture?.place(place(at: screen))
            moved(screen)
            let next = PortableDropTarget.find(at: point, in: window, offering: type)
            if next !== target { target?.handler.exit() }
            target = next
            _ = next?.handler.accepts(drop(at: point))
        case .primaryUp:
            if let handler = target?.handler { _ = handler.accepts(drop(at: point)) && handler.receive(drop(at: point)) }
            end(at: point)
        case .keyDown:
            guard event.keyCode == KeyboardKey.Escape.rawValue else { return false }
            end(at: window.mouseLocationOutsideOfEventStream)
        default: return false
        }
        return true
    }

    private func place(at point: CGPoint) -> CGRect { CGRect(x: point.x + offset.x, y: point.y + offset.y, width: size.width, height: size.height) }

    private func end(at point: CGPoint) {
        let done = ended, screen = window?.convertPoint(toScreen: point) ?? point
        target?.handler.exit()
        (ended, target, picture, monitor) = (nil, nil, nil, nil)
        done?(screen, place(at: screen))
    }
}

final class PortableFloatingPicture: FloatingPicture {
    private let view = LoomLayerView(SimpleLayer())
    private weak var window: LoomViewWindow?

    init(_ image: LoomPixelImage, frame: CGRect, in window: LoomViewWindow?) {
        self.window = window
        view.hosted.contents = image
        place(frame)
        window?.root.addSubview(view)
    }

    deinit { view.removeFromSuperview() }

    private var origin: CGPoint { window?.origin ?? .zero }
    func place(_ frame: CGRect) {
        view.frame = frame.offsetBy(dx: -origin.x, dy: -origin.y)
        view.hosted.frame = view.bounds
    }

    var pose: (frame: CGRect, alpha: CGFloat, transform: GlassTransform)? {
        (view.hosted.shownFrame.offsetBy(dx: view.frame.minX + origin.x, dy: view.frame.minY + origin.y), CGFloat(view.hosted.shownOpacity), .identity)
    }

    func play(_ motion: Value, key: String, in frame: CGRect, to end: (frame: CGRect, alpha: CGFloat, transform: GlassTransform), completion: @escaping () -> Void) -> Bool {
        view.hosted.removeKeyframes()
        place(end.frame)
        view.hosted.opacity = Float(end.alpha)
        guard let frames = LoomKeyframes.parse(motion) else { return false }
        view.hosted.applyKeyframes(frames, LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1, holdsLastFrame: false, completesWhenCut: false), completion: completion)
        return true
    }
}
