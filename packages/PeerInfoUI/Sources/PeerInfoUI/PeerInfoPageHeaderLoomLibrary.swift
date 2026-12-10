import AppAnalytics
import Cocoa
import LoomCore
import LoomUI
import TGUIKit
import TelegramTheme

protocol PeerInfoPageHeaderRow: AnyObject {
    var headerActions: PeerInfoPageHeaderActionsInput { get }
    var editing: Bool { get }
}

struct PeerInfoPageHeaderActionsInput {
    let items: [PeerInfoHeaderAction]
    let layout: PeerInfoLoomActionsLayout
    let width: CGFloat
    let top: CGFloat
    let bodyHeight: CGFloat
    let profile: Bool
    let actionsY: CGFloat
    let topicBottom: CGFloat
    let analytics: AnalyticsScreen
}

struct PeerInfoHeaderPalette {
    let gradient: [NSColor]

    var stops: (top: NSColor, middle: NSColor, edge: NSColor) {
        let clear = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
        let center = gradient.first?.usingColorSpace(.sRGB) ?? clear
        let edge = gradient.last?.usingColorSpace(.sRGB) ?? center
        let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: center.alphaComponent)
        let top = center.interpolateTo(black, fraction: 0.085) ?? center
        return (top, top.interpolateTo(edge, fraction: 0.75) ?? edge, edge)
    }

    func color(at y: CGFloat) -> NSColor {
        let (top, middle, edge) = stops
        if y <= 306 {
            return top.interpolateTo(middle, fraction: max(0, y) / 306) ?? top
        }
        return middle.interpolateTo(edge, fraction: min(1, (y - 306) / 131)) ?? edge
    }
}

final class PeerInfoPageHeaderActions {
    let images = PeerInfoLoomActionImages()
    private let titles: PeerInfoActionTitles
    private var items: [PeerInfoHeaderAction] = []
    private var analytics: AnalyticsScreen = .peerInfo
    private var menuActions: [() -> Void] = []

    init(text: LoomHostText) {
        titles = PeerInfoActionTitles(registry: text)
    }

    static func registerFonts(in context: inout LoomUIContext) {
        context.theme.nativeFonts["peerActionTile"] = .normal(.text)
    }

    func record(_ input: PeerInfoPageHeaderActionsInput) -> Value {
        items = input.items
        analytics = input.analytics
        return PeerInfoLoomActionsRecord.record(input.items, layout: input.layout, images: images, titles: titles)
    }

    func clear() {
        items = []
        images.set([:])
        titles.keep([])
    }

    func install(in libraries: LoomLibraries) {
        libraries.implementAction("peerActions.tap") { [weak self] args, _ in
            guard let self, let index = args.first?.asInt, self.items.indices.contains(index) else { return }
            self.items[index].action()
        }
        libraries.implementAction("peerActions.menuOpened") { [weak self] args, _ in
            guard let self, let index = args.first?.asInt, self.items.indices.contains(index) else { return }
            self.menuActions = self.items[index].subItems?.map(\.action) ?? []
            let via: AnalyticsValues.Via = NSApp.currentEvent?.type == .rightMouseDown ? .rightClick : .click
            Analytics.shared.send(AnalyticsEvents.menuOpen(menu: .peerInfoMore, screen: self.analytics, via: via))
        }
        libraries.implementAction("peerActions.pick") { [weak self] args, _ in
            guard let self, let index = args.first?.asInt, self.menuActions.indices.contains(index) else { return }
            let action = self.menuActions[index]
            self.menuActions = []
            action()
        }
    }
}

struct PeerInfoHeaderAvatarKey: Equatable {
    let frame: CGRect
    let scale: CGFloat
    let ring: PeerInfoHeadRingInput
    let photoDimension: CGFloat
    let photoRadius: CGFloat
    let progress: Float?
    let image: ObjectIdentifier?
}

struct PeerInfoHeaderMediaGeometry {
    let background: CGRect
    let unique: CGRect
    let pattern: CGRect
    let gifts: CGRect
    let avatar: CGRect
    let collapsedAvatar: CGRect
    let video: CGRect

    init(size: CGSize, scale: CGFloat, insetTop: CGFloat, profile: Bool, collapsedTop: CGFloat,
         photoSize: CGFloat, photoDimension: CGFloat, expandedHeight: CGFloat?, hasStory: Bool) {
        let backgroundTop = profile ? -insetTop : -110
        background = CGRect(x: 0, y: backgroundTop, width: size.width, height: size.height - backgroundTop)
        unique = CGRect(x: 0, y: -110, width: size.width, height: size.height + 110)
        pattern = CGRect(x: ((size.width - 180) / 2).rounded(), y: 20, width: 180, height: 180)
        gifts = CGRect(origin: .zero, size: size)
        let collapsedX = floor(((size.width - photoSize) / 2) * scale) / scale
        collapsedAvatar = CGRect(x: collapsedX, y: collapsedTop, width: photoSize, height: photoSize)
        if let expandedHeight {
            avatar = CGRect(x: 0, y: 0, width: size.width, height: expandedHeight + ceil(expandedHeight * 0.14))
        } else {
            avatar = collapsedAvatar
        }
        let inset: CGFloat = hasStory ? 3 : 0
        video = CGRect(x: inset, y: inset, width: photoDimension - inset * 2, height: photoDimension - inset * 2)
    }
}

struct PeerInfoPageHeaderPill {
    let id: String
    let record: PeerInfoLoomPillRecord
    let x: CGFloat
    let y: CGFloat
    let tap: () -> Void
}

final class PeerInfoPageHeaderPills {
    let images = PeerInfoLoomActionImages()
    private let registry: LoomHostText
    private var text: [String: PeerInfoPillTextRegistration] = [:]
    private var actions: [String: () -> Void] = [:]

    init(registry: LoomHostText) {
        self.registry = registry
    }

    func value(_ pills: [PeerInfoPageHeaderPill]) -> Value {
        var names: [String: CGImage] = [:]
        var actions: [String: () -> Void] = [:]
        let records = pills.map { pill -> Value in
            let key = "peerHeader:pill:" + pill.id
            let registration = text[key] ?? PeerInfoPillTextRegistration(registry: registry, prefix: key + "/")
            text[key] = registration
            names.merge(pill.record.images) { _, latest in latest }
            actions[key] = pill.tap
            return .record([
                "id": .string(pill.id), "data": registration.value(pill.record),
                "x": .double(Double(pill.x)), "y": .double(Double(pill.y)),
            ])
        }
        for key in text.keys.filter({ actions[$0] == nil }) {
            text.removeValue(forKey: key)?.clear()
        }
        self.actions = actions
        images.set(names)
        return .list(records)
    }

    func tap(_ key: String) {
        actions[key]?()
    }
}

final class PeerInfoPageCoverPattern: LoomHostedLayer {
    let layer: CALayer

    init(_ layer: CALayer) {
        self.layer = layer
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}

final class PeerInfoHeaderNavigationControl: LoomHostFramedControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class PeerInfoPageHeaderTooltip: NSObject {
    private let text: Value
    private let size: CGSize
    private let color: NSColor
    private weak var window: Window?
    private let present: (Value, [String: CGImage]) -> Void
    private var dismissed = false
    private var mask: (arrow: CGFloat, scale: CGFloat, name: String, image: CGImage)?
    private var maskSerial = 0

    init(text: NSAttributedString, color: NSColor, window: Window, present: @escaping (Value, [String: CGImage]) -> Void) {
        let layout = TextSystem.shapeAttributedText(text, maxWidth: 300, alignment: .natural, lineLimit: 1)
        self.text = PeerInfoTooltipLoomLibrary.textRecord(text, layout: layout)
        size = PeerInfoTooltipLoomLibrary.size(text: layout?.size ?? .zero)
        self.color = color
        self.window = window
        self.present = present
        super.init()
        let hide: (NSEvent) -> KeyHandlerResult = { [weak self] _ in
            self?.hide()
            return .rejected
        }
        window.set(mouseHandler: hide, with: self, for: .leftMouseDown, priority: .supreme)
        window.set(mouseHandler: hide, with: self, for: .rightMouseDown, priority: .supreme)
        window.set(mouseHandler: hide, with: self, for: .scrollWheel, priority: .supreme)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.hide() }
    }

    deinit {
        window?.removeAllHandlers(for: self)
    }

    func update(anchor: CGRect, container: NSView, scale: CGFloat) {
        guard !dismissed else { return }
        let left = PeerInfoTooltipLoomLibrary.horizontalPosition(size: size, anchor: anchor, containerWidth: container.bounds.width)
        let x = floorToScreenPixels(scale, left)
        let arrow = anchor.midX - x
        let path = PeerInfoTooltipLoomLibrary.outline(size: size, arrowX: arrow)
        if mask?.arrow != arrow || mask?.scale != scale, let image = PeerInfoTooltipLoomLibrary.strokeMask(path: path, size: size, scale: scale) {
            maskSerial &+= 1
            mask = (arrow, scale, PeerInfoLoomActionImages.prefix + "tooltip:mask:\(maskSerial)", image)
        }
        guard case var .record(data) = PeerInfoTooltipLoomLibrary.record(size: size, path: path, fill: color, mask: mask?.name ?? "", text: text) else { return }
        data["localX"] = .double(Double(x))
        data["containerX"] = .double(Double(container.frame.minX))
        data["containerY"] = .double(Double(container.frame.minY))
        data["anchorTop"] = .double(Double(anchor.minY))
        data["anchorBottom"] = .double(Double(anchor.maxY))
        data["flipped"] = .bool(container.isFlipped)
        data["scale"] = .double(Double(scale))
        data["arrowX"] = .double(Double(arrow))
        present(.record(data), mask.map { [$0.name: $0.image] } ?? [:])
    }

    func hide() {
        guard !dismissed else { return }
        dismissed = true
        window?.removeAllHandlers(for: self)
        present(.null, [:])
    }
}
