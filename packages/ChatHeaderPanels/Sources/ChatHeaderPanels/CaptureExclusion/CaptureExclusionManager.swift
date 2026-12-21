import AppKit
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

    private struct WindowExclusions {
        let window: NSWindow
        var entries: [Token: WeakViewRef] = [:]
    }

    private var windows: [ObjectIdentifier: WindowExclusions] = [:]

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

        windows[ObjectIdentifier(window), default: WindowExclusions(window: window)].entries[token] =
            WeakViewRef(view: view, observers: observers)
        reapply(for: window)
        return token
    }

    public func forceReapply(for window: NSWindow) {
        DispatchQueue.main.async {
            self.reapply(for: window)
        }
    }

    public func removeExclusion(_ token: Token, for window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard let entry = windows[key]?.entries.removeValue(forKey: token) else { return }
        entry.removeObservers()
        if windows[key]?.entries.isEmpty == true {
            windows.removeValue(forKey: key)
            clearExclusion(for: window)
        } else {
            reapply(for: window)
        }
    }

    public func cleanup() {
        for exclusions in windows.values {
            clearExclusion(for: exclusions.window)
            for entry in exclusions.entries.values {
                entry.removeObservers()
            }
        }
        windows.removeAll()
    }

    private func clearExclusion(for window: NSWindow) {
        DispatchQueue.main.async {
            setWindowCaptureExclusion(window, .zero, false)
        }
    }

    private func reapply(for window: NSWindow) {
        guard let exclusions = windows[ObjectIdentifier(window)] else { return }

        var combined = CGRect.null
        for entry in exclusions.entries.values {
            guard let view = entry.view, view.window === window, let superview = view.superview else { continue }
            var rect = superview.convert(view.frame, to: nil)
            if rect.isEmpty { continue }
            rect.origin.y = window.frame.height - rect.maxY
            combined = combined.union(rect)
        }

        if !combined.isNull {
            DispatchQueue.main.async { [combined] in
                setWindowCaptureExclusion(window, combined, true)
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
