import Cocoa
import InputDataUI
import LoomCore

final class ChatLoomSlotLayout {
    private final class ZeroTextMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            .zero
        }

        func imageSize(_ element: Element) -> CGSize {
            .zero
        }
    }

    private static var documents: [String: Document] = [:]
    private static var reportedFailures: Set<String> = []

    private let runtime: LoomRuntime
    private let engine: LayoutEngine
    private var slots: [String: NSRect] = [:]

    init?(screenID: String, logFailure: Bool = false) {
        guard let document = Self.load(screenID: screenID, logFailure: logFailure) else { return nil }
        runtime = LoomRuntime(document: document, trust: .app)
        engine = LayoutEngine(measurer: ZeroTextMeasurer())
    }

    private static func load(screenID: String, logFailure: Bool) -> Document? {
        if let cached = documents[screenID] {
            return cached
        }
        do {
            let document = try LoomScreenSource.bundled(id: screenID, bundle: .module).bundledDocument()
            documents[screenID] = document
            return document
        } catch {
            if logFailure && reportedFailures.insert(screenID).inserted {
                NSLog("Loom screen %@ failed to load: %@", screenID, String(describing: error))
            }
            return nil
        }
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
