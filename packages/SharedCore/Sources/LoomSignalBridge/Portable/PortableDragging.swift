import Foundation
import LoomApp; import LoomCore
import LoomNavigation
import LoomUI
import PlatformServices
import Strings

final class PortableDrag {
    private weak var window: LoomViewWindow?
    private let token: String, offset: CGPoint, size: CGSize
    private let moved: (CGPoint) -> Void
    private var ended: ((CGPoint, CGRect?) -> Void)?
    private var picture: PortableFloatingPicture?
    private weak var target: (any LoomPageView)?
    private var monitor: LoomEventMonitor?

    init?(_ token: String, from view: LoomPlatformView, at start: CGPoint, frame: CGRect, image: LoomPixelImage, size: CGSize,
          moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) {
        guard let window = view.window else { return nil }
        let origin = view.convert(frame.origin, to: nil)
        (self.token, self.window, self.size) = (token, window, size)
        (self.moved, self.ended, offset) = (moved, ended, CGPoint(x: origin.x - start.x, y: origin.y - start.y))
        picture = PortableFloatingPicture(image, frame: place(at: window.convertPoint(toScreen: start)), in: window)
        monitor = LoomPlatformView.input.monitor([.primaryDragged, .primaryUp, .keyDown]) { [weak self] in self?.follow($0) == true }
    }

    private func follow(_ event: LoomInputEvent) -> Bool {
        guard ended != nil, let window, event.eventWindow === window else { return false }
        let point = event.locationInWindow, screen = window.convertPoint(toScreen: point)
        switch event.eventKind {
        case .primaryDragged:
            picture?.place(place(at: screen))
            moved(screen)
            let next = sequence(first: window.root.hitTest(point), next: { $0?.superview }).lazy.compactMap { $0 as? any LoomPageView }.first
            if next !== target { target?.dragApp(token, to: nil) }
            target = next
            next?.dragApp(token, to: next?.convert(point, from: nil))
        case .primaryUp:
            target?.dragApp(token, to: target?.convert(point, from: nil), lands: true)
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
        target?.dragApp(token, to: nil)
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
