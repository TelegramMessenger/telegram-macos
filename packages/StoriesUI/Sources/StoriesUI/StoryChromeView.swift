import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import PlatformServices; import FoundationUtils

final class StoryChromeView {
    private let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }
    var bounds: CGRect { screen.view.bounds }
    let hub: StoryChromeHub
    let context: any AccountContextProtocol
    let areaState = StoryChromeAreaState()
    let captionState = StoryChromeCaptionState()
    let captionText: LoomHostText
    let captionHover = StoryCaptionLinkHover()
    weak var captionArguments: StoryArguments?
    private var published: [String: Value] = [:]
    private var viewport: CGSize = .zero
    private var batchDepth: Int = 0
    private var needsCommit = false

    let avatars: any LoomPeerAvatarSource
    private let badges = LoomSnapshotImages()
    private lazy var liveBadge = generateLiveStreamBadge(fontSize: 9.5)

    var onEvent: ((String, [Value]) -> Void)?
    weak var magnifyTarget: NSView?
    var yieldsSurface: ((NSPoint) -> Bool)?

    init?(context: any AccountContextProtocol) {
        let images = LoomPeerAvatars.make(account: context.account, fallback: badges, placeholderFont: { LoomFont.avatar($0.width > 20 ? 13 : 4) })
        let hub = StoryChromeHub()
        let libraries = LoomLibraries([])
        let captionText = LoomHostText(limit: 2)
        guard let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance),
              let screen = LoomEmbeddedScreen(
                .bundled(id: "stories.viewer.chrome", bundle: .module),
                environment: environment,
                account: context as AnyObject,
                frame: .zero,
                libraries: libraries,
                images: images,
                layers: { element in hub.hostedLayer(for: element) },
                prefetchImages: false,
                rendersInitially: false,
                hostTextRegistry: captionText
              ) else {
            return nil
        }
        self.avatars = images
        self.hub = hub
        self.captionText = captionText
        self.context = context
        self.screen = screen
        screen.view.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            screen.view.clipsToBounds = false
        }
        screen.view.backgroundToken = "clear"
        screen.view.passesThroughUnpainted = true
        screen.view.acceptsFocus = false
        screen.view.textSelectionColor = { _ in darkAppearance.colors.grayText.cgColor }
        screen.view.hostHitTest = { [weak self] point, fallback in
            let hit = fallback()
            guard let self, hit === self.screen.view, let yieldsSurface = self.yieldsSurface, self.surfaceTakes(point), yieldsSurface(point) else { return hit }
            return nil
        }
        screen.view.onHostMagnify = { [weak self] event in
            guard let self, let magnifyTarget = self.magnifyTarget, self.surfaceTakes(event: event) else { return false }
            if event.type == .smartMagnify { magnifyTarget.smartMagnify(with: event) } else { magnifyTarget.magnify(with: event) }
            return true
        }
        libraries.linkValue = { [weak self] in self?.captionLinkValue($0) }
        images.inlineEmoji = { [weak self] in self?.captionEmoji($0, size: $1, tint: $2) }
        screen.view.textMenu = { [weak self] _, request in self?.showCaptionMenu(request) }
        screen.view.copyAttributedText = nil
        screen.view.copyText = { [weak self] in self?.copyCaption($0) ?? false }
        screen.view.onHostPointerMove = { [weak self] point in
            guard let self else { return }
            captionHover.move(target: point.flatMap { self.view.nativeParagraphLink(at: $0)?.target }, view: view, interactions: captionState.interactions, value: captionLinkValue)
        }
        screen.externalScroll = { [weak self] event in
            guard let self, captionArguments?.interaction.presentation.inTransition == true else { return false }
            if let event = event as? NSEvent { view.superview?.scrollWheel(with: event) }
            return true
        }
        screen.onEvent = { [weak self] name, arguments in
            guard let self, !handleCaptionEvent(name, arguments) else { return }
            onEvent?(name, arguments)
        }
    }

    var currentEvent: PlatformInputEvent? {
        screen.view.menuEvent ?? Platform.current.input.nativeEvent
    }

    private func surfaceTakes(_ point: NSPoint) -> Bool {
        surfaceTakes(local: screen.view.convert(point, from: screen.view.superview))
    }

    private func surfaceTakes(local: NSPoint) -> Bool {
        screen.view.interactiveElement(at: local)?.style.id == "surface"
    }

    private func surfaceTakes(event: PlatformInputEvent) -> Bool {
        surfaceTakes(local: screen.view.convert(event.locationInWindow, from: nil))
    }

    func layout() {
        performBatchUpdates {
            if bounds.size != viewport {
                viewport = bounds.size
                handle("resizeChrome", [.double(viewport.width), .double(viewport.height), .double(System.backingScale)])
            }
            if captionState.content != nil, bounds.width != captionState.width {
                layoutCaption()
            }
        }
    }

    func headerAnchor(_ geometry: Value?) -> LoomPresentationHost {
        if case let .list(values)? = geometry, values.count == 4,
           let x = values[0].asDouble, let y = values[1].asDouble,
           let width = values[2].asDouble, let height = values[3].asDouble {
            return view.popoverAnchor(frame: CGRect(x: x, y: y, width: width, height: height), slot: "header")
        }
        return view.popoverAnchor(frame: .zero, slot: "header")
    }

    func areaAnchor(_ rect: CGRect) -> LoomPresentationHost {
        view.popoverAnchor(frame: rect, slot: "area")
    }

    func surfaceAnchor() -> LoomPresentationHost {
        areaAnchor(bounds)
    }

    func setShade(hasPrev: Bool, hasNext: Bool) {
        setChrome("shade", .record(["hasPrev": .bool(hasPrev), "hasNext": .bool(hasNext)]))
    }

    func handle(_ name: String, _ arguments: [Value]) {
        let runtime = screen.view.runtime
        if runtime.handle(name, arguments), runtime.hasPendingChanges { commit() }
    }

    func setLoading(_ value: StoryLoading) {
        handle("setLoading", [.record(["on": .bool(value.on), "animated": .bool(value.animated)])])
    }

    func setMute(noSound: Bool, silent: Bool) {
        setChrome("mute", .record(["noSound": .bool(noSound), "silent": .bool(silent)]))
    }

    private func setChrome(_ slot: String, _ value: Value) {
        guard published[slot] != value else { return }
        put(slot, value)
        commit()
    }

    func setHeader(_ content: LoomRecord?, animated: Bool) {
        let facts = content.map(Value.record) ?? .null
        guard published["header"] != facts else { return }
        published["header"] = facts
        let badge = content?["isLive"] == .bool(true) ? liveBadge : nil
        let size = badge?.backingSize ?? CGSize(width: 1, height: 1)
        badges.set(badge, for: "storyChrome:live")
        handle("setHeader", [facts, .double(bounds.width), .bool(animated),
                             .record(["liveW": .double(size.width), "liveH": .double(size.height)])])
    }

    func put(_ slot: String, _ value: Value) {
        guard published[slot] != value else { return }
        published[slot] = value
        screen.view.runtime.set(slot, value)
    }

    func beginBatchUpdates() {
        batchDepth += 1
    }

    func endBatchUpdates() {
        guard batchDepth > 0 else { return }
        batchDepth -= 1
        if batchDepth == 0, needsCommit {
            needsCommit = false
            screen.view.updateNow()
        }
    }

    func performBatchUpdates(_ body: () -> Void) {
        beginBatchUpdates()
        defer { endBatchUpdates() }
        body()
    }

    func commit() {
        if batchDepth > 0 {
            needsCommit = true
            return
        }
        screen.view.updateNow()
    }
}
