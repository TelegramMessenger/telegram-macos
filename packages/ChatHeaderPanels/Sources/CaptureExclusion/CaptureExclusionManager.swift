import CaptureRegions
import Dispatch
import Foundation
import LoomGeometry
import PlatformServices

public final class CaptureExclusionManager {
    public init() {}

    public struct Token: Hashable {
        public let id: UUID
        public init(id: UUID) { self.id = id }
    }

    private var regions = CaptureRegions<WindowKey, Token>()
    private var entries: [Token: Entry] = [:]
    private var resizeObservers: [WindowKey: PlatformObservation] = [:]

    public func addExclusion(for window: PlatformWindow, view: PlatformHost) -> Token {
        let token = Token(id: UUID()), key = WindowKey(window: window)
        let refresh = { [weak self, weak window] in
            if let window { self?.reapply(for: WindowKey(window: window)) }
        }
        if resizeObservers[key] == nil {
            let center = NotificationCenter.default, resize = Platform.current.application.notification(.windowDidResize)
            let observer = center.addObserver(forName: resize, object: nil, queue: nil) { [weak window] in if $0.object as AnyObject? === window { refresh() } }
            resizeObservers[key] = PlatformBlockObservation { center.removeObserver(observer) }
        }
        let observation = view.observeLayout { [weak self] in
            if self?.entries[token] != nil { refresh() }
        }
        regions.add(token, to: key)
        entries[token] = Entry(view: view, observation: observation)
        reapply(for: key)
        return token
    }

    public func forceReapply(for window: PlatformWindow) {
        DispatchQueue.main.async { self.reapply(for: WindowKey(window: window)) }
    }

    public func removeExclusion(_ token: Token, for window: PlatformWindow) {
        let window = WindowKey(window: window)
        guard let update = regions.remove(token, from: window, bounds: bounds(in: window)) else { return }
        entries.removeValue(forKey: token)?.observation.cancel()
        perform(update, for: window)
    }

    public func cleanup() {
        for window in regions.removeAll() { perform(.clear, for: window) }
        for entry in entries.values { entry.observation.cancel() }
        entries.removeAll()
    }

    private func reapply(for window: WindowKey) {
        perform(regions.update(for: window, bounds: bounds(in: window)), for: window)
    }

    private func bounds(in window: WindowKey) -> [Token: CaptureRect] {
        entries.compactMapValues { entry in
            guard let view = entry.view, view.hostWindow === window.window, let parent = view.parentHost else { return nil }
            let rect = parent.rect(view.frame, toHost: nil)
            return CaptureRect(x: Double(rect.minX), y: Double(window.window.frame.height - rect.maxY), width: Double(rect.width), height: Double(rect.height))
        }
    }

    private func perform(_ update: CaptureRegionUpdate, for window: WindowKey) {
        let frame: CGRect?
        switch update {
        case .unchanged: return
        case let .apply(rect):
            frame = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        case .clear:
            resizeObservers.removeValue(forKey: window)?.cancel()
            frame = nil
        }
        DispatchQueue.main.async { window.window.setCaptureExclusion(frame) }
    }
}

private struct Entry {
    weak var view: PlatformHost?
    let observation: PlatformObservation
}

private struct WindowKey: Hashable {
    let window: PlatformWindow
    static func == (lhs: WindowKey, rhs: WindowKey) -> Bool { lhs.window === rhs.window }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(window)) }
}

public protocol CaptureExclusionContextProviding: AnyObject {
    var captureExclusionManager: CaptureExclusionManager { get }
}

public func accountCaptureExclusionManager(for context: AnyObject) -> CaptureExclusionManager? {
    return (context as? CaptureExclusionContextProviding)?.captureExclusionManager
}
