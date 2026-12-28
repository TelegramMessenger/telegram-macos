import Foundation
import LoomCore
import LoomUI

enum ChatHeaderDocumentLayout {
    static func route(_ id: String) -> (key: String, id: String)? {
        guard let bar = id.utf8.firstIndex(of: UInt8(ascii: "|")) else { return nil }
        return (String(id[..<bar]), String(id[id.index(after: bar)...]))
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
    func media(_ element: any LoomMediaSlot) -> LoomNativeControl? { resolve(element) { $0.media(element) } }
    func hostedLayer(_ element: any LoomMediaSlot) -> LoomHostedLayer? { resolve(element) { $0.hostedLayer(element) } }
    private func resolve<Result>(_ element: any LoomMediaSlot, _ value: (ChatHeaderLoomPanelView) -> Result?) -> Result? {
        func find(_ id: String) -> Result? {
            guard id.hasPrefix("slot."), let part = parts[String(id.dropFirst(5))]?.value else { return nil }
            return value(part)
        }
        if let result = find(element.slotId) ?? element.ancestorValue(find) { return result }
        for key in parts.keys.sorted() {
            if let part = parts[key]?.value, let result = value(part) {
                return result
            }
        }
        return nil
    }
}
