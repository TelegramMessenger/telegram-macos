import Cocoa
import InputDataUI
import LoomCore
import LoomUI

final class ChatLoomSlotLayout {
    private final class ZeroTextMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            .zero
        }

        func imageSize(_ element: Element) -> CGSize {
            .zero
        }
    }

    private var runtime: LoomRuntime
    private var overrideSubscription: LoomOverrideWatcher.Subscription?
    #if DEBUG
    private var checkoutSubscription: LoomLiveRevisions.Subscription?
    #endif
    var onChange: (() -> Void)?
    private let engine: LayoutEngine
    private var slots: [String: NSRect] = [:]

    init(document: Document, trust: LoomTrust) {
        runtime = LoomRuntime(document: document, trust: trust)
        engine = LayoutEngine(measurer: ZeroTextMeasurer())
    }

    convenience init?(screenID: String, environment: LoomUIEnvironment? = nil) {
        let source = LoomScreenSource.bundled(id: screenID, bundle: .module)
        let resolver = environment?.resolver
        func load() throws -> (document: Document, trust: LoomTrust) {
            let bundled = try source.bundledDocument()
            guard let resolver else { return (bundled, .app) }
            let (document, origin) = resolver.resolve(id: screenID, bundled: bundled)
            if case .override = origin { return (document, resolver.documentTrust) }
            return (bundled, .app)
        }
        guard let resolved = try? load() else { return nil }
        self.init(document: resolved.document, trust: resolved.trust)
        let reload = { [weak self] in
            guard let self, let resolved = try? load(), resolved.document != runtime.document || resolved.trust != runtime.trust else { return }
            runtime = LoomRuntime(document: resolved.document, trust: resolved.trust)
            onChange?()
        }
        if let directory = resolver?.directory {
            overrideSubscription = LoomOverrideWatcher.shared(directory).subscribe(id: screenID) {
                DispatchQueue.main.async(execute: reload)
            }
        }
        #if DEBUG
        checkoutSubscription = LoomScreenSource.liveDocuments?.revisions.subscribe(id: screenID, reload)
        #endif
    }

    func resolve<T>(input: Value, size: CGSize, extract: ([String: NSRect]) -> T?) -> T? {
        guard runtime.handle("update", [input]) else { return nil }
        _ = runtime.flush()
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
        slots.removeAll(keepingCapacity: true)
        collect(runtime.root, origin: .zero)
        return extract(slots)
    }

    private func collect(_ element: Element, origin: CGPoint) {
        let frame = element.kind.isTransparent ? CGRect(origin: origin, size: .zero) : element.frame.offsetBy(dx: origin.x, dy: origin.y)
        if !element.kind.isTransparent, !element.style.id.isEmpty {
            slots[element.style.id] = frame
        }
        let childOrigin = element.kind.isTransparent ? origin : frame.origin
        for child in element.children {
            collect(child, origin: childOrigin)
        }
    }
}
