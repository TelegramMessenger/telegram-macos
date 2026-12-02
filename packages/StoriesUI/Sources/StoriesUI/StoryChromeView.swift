import AppKit
import CoreText
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit

private final class StoryChromeAnchor: Control {
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        userInteractionEnabled = false
        isEventLess = true
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class StoryChromeView: View {
    enum Anchor {
        case author
        case muted
        case privacy
        case more
    }

    private let screen: LoomEmbeddedScreen
    let registry: LoomHostText
    let hub: StoryChromeHub
    let context: any AccountContextProtocol
    let areaState = StoryChromeAreaState()
    let captionState = StoryChromeCaptionState()
    private(set) lazy var captionHost = StoryCaptionHostView(frame: .zero)
    var music: StoryChromeMusicContent?
    var musicBottom: CGFloat = 0
    var musicFrame: CGRect = .zero
    private let anchorView = StoryChromeAnchor(frame: .zero)
    private let areaAnchorView = StoryChromeAnchor(frame: .zero)
    private var published: [String: Value] = [:]
    private var publishedProgress = StoryChromeProgress()
    private var shade = Shade()
    private var pause = Pause()
    private var chromeHidden = false
    private var header: StoryChromeHeaderContent?
    private var headerLayout = StoryChromeHeaderLayout()
    private var headerWidth: CGFloat = -1
    private var mute = Mute()

    private struct Shade: Equatable {
        var hasPrev = false
        var hasNext = false
        var prev = false
        var next = false
    }

    private struct Pause: Equatable {
        var shown = false
        var label = ""
        var animated = false
    }

    private struct Mute: Equatable {
        var image = ""
        var label = ""
    }

    let images: StoryChromeImages

    var progress = StoryChromeProgress() {
        didSet { publishProgress() }
    }

    var onEvent: ((String, [Value]) -> Void)?

    var pauseShown: Bool {
        pause.shown
    }

    var dateTargetPeerId: PeerId? {
        header?.dateTargetPeerId
    }

    init?(context: any AccountContextProtocol) {
        let images = StoryChromeImages(account: context.account)
        let registry = LoomHostText(limit: 32)
        let hub = StoryChromeHub()
        guard let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance),
              let screen = LoomEmbeddedScreen(
                .bundled(id: "stories.viewer.chrome", bundle: .module),
                environment: environment,
                account: context as AnyObject,
                frame: .zero,
                images: images,
                media: { element, _ in hub.control(for: element) },
                layers: { element in hub.hostedLayer(for: element) },
                prefetchImages: false,
                rendersInitially: false,
                hostTextRegistry: registry
              ) else {
            return nil
        }
        self.images = images
        self.registry = registry
        self.hub = hub
        self.context = context
        self.screen = screen
        super.init(frame: .zero)
        layer?.masksToBounds = false
        screen.view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            clipsToBounds = false
            screen.view.clipsToBounds = false
        }
        screen.view.backgroundToken = "clear"
        screen.view.passesThroughUnpainted = true
        screen.view.acceptsFocus = false
        addSubview(screen.view)
        addSubview(anchorView)
        addSubview(areaAnchorView)
        hub.caption = { [weak self] in
            self.map { StoryCaptionControl(host: $0.captionHost) }
        }
        screen.onEvent = { [weak self] name, arguments in
            self?.onEvent?(name, arguments)
        }
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var currentEvent: NSEvent? {
        screen.view.menuEvent ?? NSApp.currentEvent
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    override func layout() {
        super.layout()
        screen.view.frame = bounds
        if header != nil, bounds.width != headerWidth {
            layoutHeader(animated: false)
        }
        if bounds.size != areaState.size {
            layoutAreas(animated: false)
            layoutCaption()
        }
    }

    func anchor(for anchor: Anchor) -> Control {
        let rect: CGRect
        switch anchor {
        case .author: rect = headerLayout.author
        case .muted: rect = headerLayout.muted
        case .privacy: rect = headerLayout.privacy
        case .more: rect = headerLayout.more
        }
        anchorView.frame = rect
        return anchorView
    }

    func areaAnchor(_ rect: CGRect) -> Control {
        areaAnchorView.frame = rect
        return areaAnchorView
    }

    func anchorForMusic() -> Control {
        areaAnchor(musicFrame)
    }

    func setShade(hasPrev: Bool, hasNext: Bool, prev: Bool, next: Bool, animated: Bool) {
        let value = Shade(hasPrev: hasPrev, hasNext: hasNext, prev: prev, next: next)
        guard value != shade else { return }
        shade = value
        put("shade", .record([
            "hasPrev": .bool(value.hasPrev),
            "hasNext": .bool(value.hasNext),
            "prev": .bool(value.prev),
            "next": .bool(value.next),
            "animated": .bool(animated),
        ]))
        commit()
    }

    func setPause(shown: Bool, label: String, animated: Bool) {
        let value = Pause(shown: shown, label: label, animated: animated)
        guard value != pause else { return }
        pause = value
        put("pause", .record(["shown": .bool(shown), "label": .string(label), "animated": .bool(animated)]))
        commit()
    }

    func setHidden(_ value: Bool, animated: Bool) {
        guard value != chromeHidden else { return }
        chromeHidden = value
        put("ui", .record(["hidden": .bool(value), "animated": .bool(animated)]))
        commit()
    }

    func setMute(image: String, label: String) {
        let value = Mute(image: image, label: label)
        guard value != mute else { return }
        mute = value
        put("mute", .record(["image": .string(image), "label": .string(label)]))
        commit()
    }

    func setHeader(_ content: StoryChromeHeaderContent?, animated: Bool) {
        guard content != header || bounds.width != headerWidth else { return }
        header = content
        layoutHeader(animated: animated)
    }

    private func layoutHeader(animated: Bool) {
        guard let content = header else {
            headerLayout = StoryChromeHeaderLayout()
            headerWidth = bounds.width
            put("head", .record(["visible": .bool(false), "animated": .bool(animated)]))
            commit()
            return
        }
        let width = bounds.width
        headerWidth = width

        var sizes = StoryChromeHeaderSizes()
        let nameLayout = content.author.flatMap { shape($0.name, width: StoryChromeHeaderLayout.authorNameMaxWidth, lineLimit: nil, truncation: .end) }
        sizes.authorName = nameLayout?.size ?? .zero
        sizes.repostIcon = content.repost != nil ? StoryChromeImages.repostSize : .zero
        sizes.live = content.isLive ? StoryChromeImages.liveSize : .zero

        let textWidth = max(1, StoryChromeHeaderLayout.textWidth(width: width, content: content, authorNameWidth: sizes.authorName.width))
        let titleLayout = shape(content.title, width: textWidth, lineLimit: 1, truncation: .middle)
        let dateLayout = shape(content.date, width: textWidth, lineLimit: 1, truncation: .end)
        sizes.title = titleLayout?.size ?? .zero
        sizes.date = dateLayout?.size ?? .zero

        let layout = StoryChromeHeaderLayout.make(width: width, content: content, sizes: sizes)
        headerLayout = layout

        let titleSpans = spans(titleLayout, text: content.title.string, key: "title")
        let dateSpans = spans(dateLayout, text: content.date.string, key: "date")
        let nameSpans = spans(nameLayout, text: content.author?.name.string ?? "", key: "name")
        put("head", StoryChromeHeaderRecord.make(content: content, layout: layout, animated: animated, titleSpans: titleSpans, dateSpans: dateSpans, nameSpans: nameSpans))
        commit()
    }

    func shape(_ text: NSAttributedString, width: CGFloat, lineLimit: Int?, truncation: CTLineTruncationType) -> LoomHostTextLayout? {
        let layoutWidth = lineLimit == 1 ? max(1, width) : width
        return TextSystem.shapeAttributedText(text, maxWidth: layoutWidth, alignment: .natural, lineLimit: lineLimit, truncation: truncation)
    }

    func spans(_ layout: LoomHostTextLayout?, text: String, key: String) -> Value {
        guard let layout else {
            registry.unregister(key)
            return .list([])
        }
        let ink = layout.withFixedColors()
        let generation = registry.register(key, ink)
        return .list([.record(["text": .string(text), "host": .string(key), "gen": .int(Int(generation))])])
    }

    private func publishProgress() {
        var next = progress
        let now = CACurrentMediaTime()
        if let clock = next.clock, let previous = publishedProgress.clock, next.count == publishedProgress.count, next.selected == publishedProgress.selected, clock.continues(previous, at: now) {
            next.clock = previous
            next.value = publishedProgress.value
        }
        guard next != publishedProgress else { return }
        publishedProgress = next
        put("bar", next.bar)
        put("clock", next.clock?.value ?? .null)
        commit()
    }

    func put(_ slot: String, _ value: Value) {
        guard published[slot] != value else { return }
        published[slot] = value
        screen.view.runtime.set(slot, value)
    }

    func commit() {
        screen.view.updateNow()
    }
}
