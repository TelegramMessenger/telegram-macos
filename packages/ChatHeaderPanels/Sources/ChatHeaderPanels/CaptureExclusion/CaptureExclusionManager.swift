import AppKit
import CaptureRegions
import ObjcUtils

public final class CaptureExclusionManager {

    public init() {
    }

    public struct Token: Hashable {
        public let id: UUID
        public init(id: UUID) {
            self.id = id
        }
    }

    private var regions = CaptureRegions<NSWindow, Token>()
    private var entries: [Token: WeakViewRef] = [:]

    public func addExclusion(for window: NSWindow, view: NSView) -> Token {
        let token = Token(id: UUID())
        var observers: [NSObjectProtocol] = []
        let reapplyBlock: (Notification) -> Void = { [weak self, weak window] _ in
            guard let window = window else { return }
            self?.reapply(for: window)
        }

        view.postsFrameChangedNotifications = true
        observers.append(NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: view,
            queue: .main,
            using: reapplyBlock
        ))

        if let scrollView = view.enclosingScrollView {
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main,
                using: reapplyBlock
            ))
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: scrollView.contentView,
                queue: .main,
                using: reapplyBlock
            ))
        }

        if let superview = view.superview {
            superview.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: superview,
                queue: .main,
                using: reapplyBlock
            ))
        }

        regions.add(token, to: window)
        entries[token] = WeakViewRef(view: view, observers: observers)
        reapply(for: window)
        return token
    }

    public func forceReapply(for window: NSWindow) {
        DispatchQueue.main.async {
            self.reapply(for: window)
        }
    }

    public func removeExclusion(_ token: Token, for window: NSWindow) {
        guard let update = regions.remove(token, from: window, bounds: bounds(in: window)) else { return }
        entries.removeValue(forKey: token)?.removeObservers()
        perform(update, for: window)
    }

    public func cleanup() {
        for window in regions.removeAll() {
            perform(.clear, for: window)
        }
        for entry in entries.values {
            entry.removeObservers()
        }
        entries.removeAll()
    }

    private func reapply(for window: NSWindow) {
        perform(regions.update(for: window, bounds: bounds(in: window)), for: window)
    }

    private func bounds(in window: NSWindow) -> [Token: CaptureRect] {
        entries.compactMapValues { entry in
            guard let view = entry.view, view.window === window, let superview = view.superview else { return nil }
            let rect = superview.convert(view.frame, to: nil)
            return CaptureRect(x: Double(rect.minX), y: Double(window.frame.height - rect.maxY), width: Double(rect.width), height: Double(rect.height))
        }
    }

    private func perform(_ update: CaptureRegionUpdate, for window: NSWindow) {
        switch update {
        case .unchanged:
            break
        case let .apply(rect):
            DispatchQueue.main.async {
                setWindowCaptureExclusion(window, CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height), true)
            }
        case .clear:
            DispatchQueue.main.async {
                setWindowCaptureExclusion(window, .zero, false)
            }
        }
    }
}

private struct WeakViewRef {
    weak var view: NSView?
    let observers: [NSObjectProtocol]

    func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

public protocol CaptureExclusionContextProviding: AnyObject {
    var captureExclusionManager: CaptureExclusionManager { get }
}

public func accountCaptureExclusionManager(for context: AnyObject) -> CaptureExclusionManager? {
    return (context as? CaptureExclusionContextProviding)?.captureExclusionManager
}
