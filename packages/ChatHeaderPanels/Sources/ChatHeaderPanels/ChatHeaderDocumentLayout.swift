import Cocoa
import LoomCore
import LoomUI


struct ChatHeaderDocumentSlot: Equatable {
    let key: String
    let kind: String
    let tags: String
    let height: CGFloat

    init(key: String, kind: String, tags: String = "", height: CGFloat) {
        self.key = key
        self.kind = kind
        self.tags = tags
        self.height = height
    }

    var entry: Value {
        .record(["key": .string(key), "kind": .string(kind), "tags": .string(tags)])
    }
}

struct ChatHeaderDocumentStack: Equatable {
    let slots: [ChatHeaderDocumentSlot]
    let frame: NSRect?
    let motion: ChatHeaderLoomMotion
    let animated: Bool

    init(_ slots: [ChatHeaderDocumentSlot] = [], frame: NSRect? = nil, motion: ChatHeaderLoomMotion = .none, animated: Bool) {
        let visible = !slots.isEmpty && (frame?.height ?? 0) > 0
        self.slots = visible ? slots : []
        self.frame = visible ? frame : nil
        self.motion = visible ? motion : .none
        self.animated = animated
    }

    var record: Value {
        let entries: [Value] = slots.map { slot in
            .record([
                "key": .string(slot.key),
                "kind": .string(slot.kind),
                "tags": .string(slot.tags),
                "h": .double(Double(slot.height)),
            ])
        }
        return .record([
            "shown": .bool(frame != nil),
            "x": .double(Double(frame?.minX ?? 0)),
            "y": .double(Double(frame?.minY ?? 0)),
            "h": .double(Double(frame?.height ?? 0)),
            "duration": .double(motion.duration),
            "curve": .string(motion.curve),
            "animated": .bool(animated),
            "border": .double(Double(CGFloat.borderSize)),
            "slots": .list(entries),
        ])
    }
}

struct ChatHeaderDocumentInline: Equatable {
    let frame: NSRect?
    let slot: ChatHeaderDocumentSlot?
    private let motion: ChatHeaderLoomMotion
    let animated: Bool

    init(_ slot: ChatHeaderDocumentSlot? = nil, frame: NSRect? = nil, motion: ChatHeaderLoomMotion = .none, animated: Bool) {
        if let slot, let frame {
            self.slot = ChatHeaderDocumentSlot(key: slot.key, kind: slot.kind, tags: slot.tags, height: frame.height)
            self.frame = frame
            self.motion = motion
        } else {
            self.slot = nil
            self.frame = nil
            self.motion = .none
        }
        self.animated = animated
    }

    var record: Value {
        guard let frame, let slot else { return .record(["shown": .bool(false), "animated": .bool(animated)]) }
        return .record([
            "shown": .bool(true), "x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)), "h": .double(Double(frame.height)),
            "duration": .double(motion.duration), "curve": .string(motion.curve),
            "animated": .bool(animated), "slot": slot.entry,
        ])
    }
}

enum ChatHeaderDocumentLayout {
    static func route(_ id: String) -> (key: String, id: String)? {
        guard let bar = id.firstIndex(of: "|") else { return nil }
        return (String(id[..<bar]), String(id[id.index(after: bar)...]))
    }
}

struct ChatHeaderDocumentRegions {
    var bar: [NSRect] = []
    var stack: NSRect?
    var inline: NSRect?
    var selection: NSRect?

    var rects: [NSRect] {
        bar + [inline, stack, selection].compactMap { $0 }
    }
}

final class ChatHeaderDocumentAnchors {
    private var anchors: [String: (view: LoomPresentationHost, id: String)] = [:]

    func anchor(for id: String, slot: String, in screen: LoomView) -> NSView? {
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

    func remove(slot: String) {
        anchors.removeValue(forKey: slot)?.view.removeFromSuperview()
    }

    func refresh(in screen: LoomView) {
        for (_, anchor) in anchors {
            guard let element = screen.element(id: anchor.id) else { continue }
            anchor.view.frame = screen.absoluteFrame(element)
        }
    }
}

final class ChatHeaderDocumentParts {
    private struct WeakPart {
        weak var value: ChatHeaderLoomPanelView?
    }

    private var parts: [String: WeakPart] = [:]
    private var nextKey = 0

    subscript(key: String) -> ChatHeaderLoomPanelView? {
        parts[key]?.value
    }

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

    func remove(_ key: String) {
        parts[key] = nil
    }

    var imageSources: [LoomImageSource] {
        parts.keys.sorted().compactMap { parts[$0]?.value?.images }
    }

    func media(_ element: Element) -> LoomNativeControl? {
        resolve(element) { $0.media(element) }
    }

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        resolve(element) { $0.hostedLayer(element) }
    }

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
