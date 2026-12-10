import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TGUIKit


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
    var animated: Bool
    var immediateSlot: String?

    init(_ slots: [ChatHeaderDocumentSlot] = [], frame: NSRect? = nil, motion: ChatHeaderLoomMotion = .none, animated: Bool, immediateSlot: String? = nil) {
        let visible = !slots.isEmpty && (frame?.height ?? 0) > 0
        self.slots = visible ? slots : []
        self.frame = visible ? frame : nil
        self.motion = visible ? motion : .none
        self.animated = animated
        self.immediateSlot = visible && animated ? immediateSlot : nil
    }

    func keepingMotion(from previous: Self?) -> Self {
        guard let previous, frame == previous.frame, slots == previous.slots else { return self }
        return previous
    }

    func hasSameRecord(as previous: Self) -> Bool {
        frame?.origin == previous.frame?.origin && frame?.height == previous.frame?.height &&
            slots == previous.slots && motion == previous.motion &&
            animated == previous.animated && immediateSlot == previous.immediateSlot
    }

    var record: Value {
        let fade = animated ? ChatHeaderDocumentLayout.slotFade : ""
        let entries: [Value] = slots.map { slot in
            .record([
                "key": .string(slot.key),
                "kind": .string(slot.kind),
                "tags": .string(slot.tags),
                "h": .double(Double(slot.height)),
                "fade": .string(slot.key == immediateSlot ? "" : fade),
            ])
        }
        return .record([
            "shown": .bool(frame != nil),
            "x": .double(Double(frame?.minX ?? 0)),
            "y": .double(Double(frame?.minY ?? 0)),
            "h": .double(Double(frame?.height ?? 0)),
            "duration": .double(motion.duration),
            "curve": .string(motion.curve),
            "exit": .string(animated ? ChatHeaderDocumentLayout.exitFade : ""),
            "border": .double(Double(CGFloat.borderSize)),
            "slots": .list(entries),
        ])
    }
}

struct ChatHeaderDocumentBadge: Equatable {
    let text: String
    let frame: NSRect
    let color: String
}

struct ChatHeaderDocumentBar: Equatable {
    struct PillAccessibility: Equatable {
        static func statusValue(activity: String?, status: String?) -> String {
            activity ?? status ?? ""
        }

        var label = ""
        var value = ""
        var action = ""

        var record: Value {
            .record(["label": .string(label), "value": .string(value), "action": .string(action)])
        }
    }

    var height: CGFloat = ChatHeaderBubblesView.totalHeight
    var back: NSRect?
    var backLabel: String = ""
    var edge: NSRect?
    var pill: NSRect?
    var avatar: NSRect = .zero
    var pillAccessibility = PillAccessibility()
    var cluster: NSRect?
    var plugin: NSRect?
    var badge: ChatHeaderDocumentBadge?

    var hitRegions: [String: NSRect] {
        var regions: [String: NSRect] = [:]
        regions["back"] = back
        regions["edge"] = edge
        regions["pill"] = pill
        regions["cluster"] = cluster
        regions["plugin"] = plugin
        return regions
    }

    private static func frame(_ rect: NSRect?, _ extra: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "shown": .bool(rect != nil),
            "x": .double(Double(rect?.minX ?? 0)),
            "y": .double(Double(rect?.minY ?? 0)),
            "w": .double(Double(rect?.width ?? 0)),
            "h": .double(Double(rect?.height ?? 0)),
        ]
        for (key, value) in extra {
            fields[key] = value
        }
        return .record(fields)
    }

    func record(tint: Value, appearance: String, motion: ChatHeaderLoomMotion) -> Value {
        .record([
            "on": .bool(true),
            "height": .double(Double(height)),
            "tint": tint,
            "appearance": .string(appearance),
            "duration": .double(motion.duration),
            "curve": .string(motion.curve),
            "back": Self.frame(back, ["label": .string(backLabel)]),
            "edge": Self.frame(edge),
            "pill": Self.frame(pill, [
                "ax": .double(Double(avatar.minX)),
                "ay": .double(Double(avatar.minY)),
                "aw": .double(Double(avatar.width)),
                "ah": .double(Double(avatar.height)),
            ]),
            "cluster": Self.frame(cluster),
            "plugin": Self.frame(plugin),
            "badge": Self.frame(badge?.frame, ["text": .string(badge?.text ?? ""), "color": .string(badge?.color ?? "")]),
        ])
    }
}

enum ChatHeaderDocumentLayout {
    static let slotFade = "fade/0.2|fade/0.2"
    static let exitFade = "|fade/0.2"

    static func badgeFrame(pill: NSRect, avatar: NSRect, textWidth: CGFloat) -> NSRect {
        NSRect(x: pill.minX + avatar.minX - 4, y: pill.minY + avatar.minY - 5, width: max(16, textWidth + 8), height: 16)
    }

    static func positions(_ slots: [ChatHeaderDocumentSlot], top: CGFloat) -> [(slot: ChatHeaderDocumentSlot, y: CGFloat)] {
        var y = top
        var placed: [(slot: ChatHeaderDocumentSlot, y: CGFloat)] = []
        for slot in slots {
            let start = slot.kind == "monoforum" ? 0 : y
            placed.append((slot, start))
            y = start + slot.height
        }
        return placed
    }

    static let inlineAppearFade = "fade/0.2|"

    private static let hiddenInline: Value = .record([
        "shown": .bool(false),
        "x": .double(0), "y": .double(0), "w": .double(0), "h": .double(0),
        "duration": .double(0), "curve": .string("easeOut"),
        "exit": .string(""),
        "fade": .string(""),
        "slot": ChatHeaderDocumentSlot(key: "", kind: "", height: 0).entry,
    ])
    private static let fadingHiddenInline = withExit(hiddenInline, animated: true)

    static func inline(_ slot: ChatHeaderDocumentSlot?, frame: NSRect?, motion: ChatHeaderLoomMotion, animated: Bool, entering: Bool = false) -> Value {
        guard let slot, let frame else {
            return animated ? fadingHiddenInline : hiddenInline
        }
        return .record([
            "shown": .bool(true),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
            "duration": .double(motion.duration),
            "curve": .string(motion.curve),
            "exit": .string(animated ? exitFade : ""),
            "fade": .string(animated && entering ? inlineAppearFade : ""),
            "slot": slot.entry,
        ])
    }

    static func withExit(_ value: Value, animated: Bool) -> Value {
        guard case var .record(fields) = value else { return value }
        fields["exit"] = .string(animated ? exitFade : "")
        return .record(fields)
    }

    static func route(_ id: String) -> (key: String, id: String)? {
        guard let bar = id.firstIndex(of: "|") else { return nil }
        return (String(id[..<bar]), String(id[id.index(after: bar)...]))
    }
}

struct ChatHeaderDocumentRegions {
    var bar: [String: NSRect] = [:]
    var stack: NSRect?
    var inline: NSRect?

    func region(at point: NSPoint) -> String? {
        if let inline, inline.contains(point) {
            return "pinned"
        }
        if let stack, stack.contains(point) {
            return "panels"
        }
        return bar.first(where: { $0.value.contains(point) })?.key
    }

    func frame(_ id: String) -> NSRect? {
        switch id {
        case "pinned":
            return inline
        case "panels":
            return stack.map { NSRect(x: $0.minX + ChatHeaderStackLoom.panelsGlassInset, y: $0.minY, width: max(0, $0.width - ChatHeaderStackLoom.panelsGlassInset * 2), height: $0.height) }
        default:
            return bar[id]
        }
    }
}

final class ChatHeaderDocumentAnchors {
    private var anchors: [String: (view: View, id: String)] = [:]

    func anchor(for id: String, slot: String, in host: NSView, screen: LoomView) -> NSView? {
        guard let element = screen.element(id: id) else { return nil }
        let view: View
        if let existing = anchors[slot]?.view {
            view = existing
        } else {
            view = View()
            view.isEventLess = true
            host.addSubview(view)
        }
        anchors[slot] = (view, id)
        view.frame = host.convert(screen.absoluteFrame(element), from: screen)
        return view
    }

    func remove(slot: String) {
        anchors.removeValue(forKey: slot)?.view.removeFromSuperview()
    }

    func refresh(in host: NSView, screen: LoomView) {
        for (_, anchor) in anchors {
            guard let element = screen.element(id: anchor.id) else { continue }
            anchor.view.frame = host.convert(screen.absoluteFrame(element), from: screen)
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
        var current: Element? = element
        while let candidate = current {
            let id = candidate.style.id
            if id.hasPrefix("slot."), let part = parts[String(id.dropFirst(5))]?.value, let native = part.media(element) {
                return native
            }
            current = candidate.parent
        }
        for key in parts.keys.sorted() {
            if let native = parts[key]?.value?.media(element) {
                return native
            }
        }
        return nil
    }
}
