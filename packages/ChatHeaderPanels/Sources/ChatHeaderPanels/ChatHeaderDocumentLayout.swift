import Foundation
import LoomCore
import LoomUI

enum ChatHeaderDocumentLayout {
    static func route(_ id: String) -> (key: String, id: String)? {
        guard let bar = id.firstIndex(of: "|") else { return nil }
        return (String(id[..<bar]), String(id[id.index(after: bar)...]))
    }
}
final class ChatHeaderDocumentAnchors {
    private var anchors: [String: (view: LoomPresentationHost, id: String)] = [:]
    func anchor(for id: String, slot: String, in screen: LoomView) -> LoomPresentationHost? {
        guard let element = screen.element(id: id) else { return nil }
        let view: LoomPresentationHost
        if let existing = anchors[slot]?.view {
            view = existing
        } else {
            view = LoomPresentationHost(frame: .zero)
            screen.addSubview(view)
        }
        anchors[slot] = (view, id)
        view.frame = screen.absoluteFrame(element)
        return view
    }
    func remove(slot: String) { anchors.removeValue(forKey: slot)?.view.removeFromSuperview() }
    func refresh(in screen: LoomView) {
        for (_, anchor) in anchors {
            guard let element = screen.element(id: anchor.id) else { continue }
            anchor.view.frame = screen.absoluteFrame(element)
        }
    }
}
final class ChatHeaderDocumentParts {
    private struct WeakPart { weak var value: ChatHeaderLoomPanelView? }
    private var parts: [String: WeakPart] = [:]
    private var nextKey = 0
    subscript(key: String) -> ChatHeaderLoomPanelView? { parts[key]?.value }
    func attach(_ part: ChatHeaderLoomPanelView, key: String?) -> String {
        let resolved: String
        if let key {
            resolved = key
        } else {
            nextKey += 1
            resolved = "p\(nextKey)"
        }
        parts[resolved] = WeakPart(value: part)
        return resolved
    }
    func remove(_ key: String) { parts[key] = nil }
    var imageSources: [LoomImageSource] { parts.keys.sorted().compactMap { parts[$0]?.value?.images } }
    func media(_ element: Element) -> LoomNativeControl? { resolve(element) { $0.media(element) } }
    func hostedLayer(_ element: Element) -> LoomHostedLayer? { resolve(element) { $0.hostedLayer(element) } }
    private func resolve<Result>(_ element: Element, _ value: (ChatHeaderLoomPanelView) -> Result?) -> Result? {
        var current: Element? = element
        while let candidate = current {
            let id = candidate.style.id
            if id.hasPrefix("slot."), let part = parts[String(id.dropFirst(5))]?.value, let result = value(part) {
                return result
            }
            current = candidate.parent
        }
        for key in parts.keys.sorted() {
            if let part = parts[key]?.value, let result = value(part) {
                return result
            }
        }
        return nil
    }
}
