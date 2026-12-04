import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
import InputDataUI
import LoomCore
import LoomUI

struct ChatInputFieldButtonsLoomItem: Equatable {
    enum HoldBehavior: String {
        case suppressTap
        case activateOnRelease
        case menu
    }

    let id: String
    let frame: NSRect
    let shown: Bool
    let image: CGImage?
    let hoverHighlight: Bool
    let selected: Bool
    let press: CGFloat
    let help: String
    let label: String
    let hoverOpen: Bool
    var holdBehavior: HoldBehavior = .suppressTap

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.frame == rhs.frame && lhs.shown == rhs.shown
            && lhs.image === rhs.image && lhs.hoverHighlight == rhs.hoverHighlight
            && lhs.selected == rhs.selected && lhs.press == rhs.press
            && lhs.help == rhs.help && lhs.label == rhs.label && lhs.hoverOpen == rhs.hoverOpen
            && lhs.holdBehavior == rhs.holdBehavior
    }
}

final class ChatInputFieldButtonsLoomHost {
    let screen: ChatInputPartScreen
    let container = ChatInputButtonsLoomContainer()
    private let images: ChatLoomImageMap
    private var shown: Set<String> = []
    private var records: [String: Value] = [:]
    private var order: [String] = []
    private struct Departure {
        let id: String
        let value: Value
        let token = UUID()
        var rendered = false
    }

    private var departed: [Departure] = []
    private var visibilityAnimationPending = false
    private var size: NSSize = .zero
    private static let immediateMove = ChatInputButtonsLoomMotion.record(.immediate)
    private var move: Value = immediateMove
    private var last: Value = .null
    private var lastItems: [ChatInputFieldButtonsLoomItem]?
    private var lastBackingScale: CGFloat?
    private var highlightCache: (source: CGImage, result: CGImage)?

    convenience init?(context: any AccountContextProtocol, size: NSSize, libraries: LoomLibraries) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.init(environment: environment, size: size, libraries: libraries)
    }

    init?(environment: LoomUIEnvironment, size: NSSize, libraries: LoomLibraries) {
        let images = ChatLoomImageMap(prefix: "chatFieldButton", unique: true)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.fieldbuttons", bundle: .module), environment: environment, account: nil, frame: frame, state: [:], libraries: libraries, images: images) else { return nil }
        self.screen = screen
        self.images = images
        self.size = size
        container.frame = frame
        screen.onRender = { [weak self] in self?.didRender() }
    }

    func mount() {
        screen.view.frame = container.bounds
        if screen.view.superview !== container {
            container.addSubview(screen.view)
        }
    }

    private func highlight(_ image: CGImage) -> CGImage {
        if let cache = highlightCache, cache.source === image {
            return cache.result
        }
        let result = ControlStyle().highlight(image: image)
        highlightCache = (image, result)
        return result
    }

    func sync(items: [ChatInputFieldButtonsLoomItem], size: NSSize, animated: Bool, transition: ContainedViewLayoutTransition) {
        let nextMove = transition.isAnimated ? ChatInputButtonsLoomMotion.record(transition) : Self.immediateMove
        let backingScale = System.backingScale
        if size == self.size, lastBackingScale == backingScale, lastItems == items {
            if move != nextMove {
                move = nextMove
                apply()
            }
            return
        }
        lastItems = items
        lastBackingScale = backingScale
        self.size = size
        container.frame = NSRect(origin: .zero, size: size)
        if screen.view.superview === container {
            screen.view.frame = container.bounds
        }
        move = nextMove
        var next: [String: Value] = [:]
        var nextOrder: [String] = []
        var rects: [NSRect] = []
        var names = Set<String>()
        var nextShown = Set<String>()

        for item in items {
            let frame = item.frame
            let normal = item.image
            let highlighted = item.hoverHighlight ? normal.map { highlight($0) } : nil
            let icon = item.selected ? (highlighted ?? normal) : normal
            let iconName = images.name(item.id, icon)
            let hoverName = item.hoverHighlight ? images.name(item.id + ".hover", highlighted) : ""
            names.insert(iconName)
            names.insert(hoverName)
            let iconSize = icon?.backingSize ?? .zero
            next[item.id] = .record(LoomRecord([
                "id": .string(item.id),
                "x": .double(Double(frame.minX)),
                "y": .double(Double(frame.minY)),
                "w": .double(Double(frame.width)),
                "h": .double(Double(frame.height)),
                "icon": .string(iconName),
                "hover": .string(hoverName),
                "iw": .double(Double(iconSize.width)),
                "ih": .double(Double(iconSize.height)),
                "ix": .double(Double((frame.width - iconSize.width) / 2)),
                "iy": .double(Double((frame.height - iconSize.height) / 2)),
                "state": .string(item.shown ? "shown" : "hidden"),
                "press": .double(Double(item.press)),
                "help": .string(item.help),
                "label": .string(item.label),
                "hov": .bool(item.hoverOpen),
                "hold": .string(item.holdBehavior.rawValue),
            ]))
            nextOrder.append(item.id)
            if item.shown {
                rects.append(frame)
                nextShown.insert(item.id)
            }
        }

        departed.removeAll { next[$0.id] != nil }
        if animated, shown != nextShown {
            visibilityAnimationPending = true
            for id in order where next[id] == nil && shown.contains(id) {
                guard case let .record(record)? = records[id] else { continue }
                departed.append(Departure(id: id, value: .record(record.merging(["state": .string("gone")]))))
            }
        }
        for departure in departed {
            if case let .record(record) = departure.value {
                names.insert(record["icon"]?.asString ?? "")
                names.insert(record["hover"]?.asString ?? "")
            }
        }

        records = next
        order = nextOrder
        shown = nextShown
        container.hitRects = rects
        apply()
        images.keep(names)
    }

    private func didRender() {
        visibilityAnimationPending = false
        for index in departed.indices where !departed[index].rendered {
            departed[index].rendered = true
            let token = departed[index].token
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, let index = self.departed.firstIndex(where: { $0.token == token }) else { return }
                self.departed.remove(at: index)
                self.lastItems = nil
                self.apply()
            }
        }
    }

    func frame(of id: String) -> NSRect? {
        guard case let .record(record)? = records[id] else { return nil }
        return NSRect(x: record["x"]?.asDouble ?? 0, y: record["y"]?.asDouble ?? 0, width: record["w"]?.asDouble ?? 0, height: record["h"]?.asDouble ?? 0)
    }

    private func apply() {
        let buttons = order.compactMap { records[$0] } + departed.map(\.value)
        let content: Value = .record(LoomRecord([
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "move": move,
            "buttons": .list(buttons),
        ]))
        guard content != last else { return }
        last = content
        guard case let .record(record) = content else { return }
        _ = screen.handle("update", [.record(record.merging(["anim": .bool(visibilityAnimationPending)]))])
    }

    func isShown(_ id: String) -> Bool {
        shown.contains(id)
    }
}
