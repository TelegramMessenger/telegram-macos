import LoomSignalBridge
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import PlatformServices

final class StoryChromeView {
    private let screen: LoomEmbeddedScreen
    var view: any LoomPageView { screen.platformView }
    var bounds: CGRect { screen.platformView.bounds }
    let context: any AccountContextProtocol
    let areaState = StoryChromeAreaState()
    let captionState = StoryChromeCaptionState()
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
    weak var magnifyTarget: PlatformHost?
    var yieldsSurface: ((CGPoint) -> Bool)?

    init?(context: any AccountContextProtocol) {
        let images = LoomPeerAvatars.make(account: context.account, fallback: badges, placeholderFont: { LoomFont.avatar($0.width > 20 ? 13 : 4) })
        let libraries = LoomLibraries([])
        weak var owner: StoryChromeView?
        guard let base = InputDataUIHooks.loomEnvironment(darkAppearance),
              let screen = LoomEmbeddedScreen(
                .bundled(id: "stories.viewer.chrome", bundle: .module),
                environment: base.derived {
                    var look = base.refreshTheme()
                    look.textMenu = { _, request in owner?.showCaptionMenu(request) }
                    look.copyText = { owner?.copyCaption($0) ?? false }
                    look.copyAttributedText = nil
                    look.theme.colors["selection"] = darkAppearance.colors.grayText.cgColor
                    look.theme.hostTextContentFilter = presentation.hostTextContentFilter
                    return look
                },
                account: context as AnyObject,
                frame: .zero,
                libraries: libraries,
                images: images,
                prefetchImages: false,
                rendersInitially: false
              ) else {
            return nil
        }
        self.avatars = images
        self.context = context
        self.screen = screen
        owner = self
        screen.platformView.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            screen.platformView.clipsToBounds = false
        }
        screen.platformView.backgroundToken = "clear"
        screen.platformView.passesThroughUnpainted = true
        screen.platformView.acceptsFocus = false
        screen.platformView.hostHitTest = { [weak self] point, fallback in
            let hit = fallback()
            guard let self, hit === self.screen.platformView, let yieldsSurface = self.yieldsSurface, self.surfaceTakes(point), yieldsSurface(point) else { return hit }
            return nil
        }
        (screen.platformView as? LoomView)?.onHostMagnify = { [weak self] event in
            guard let self, let magnifyTarget = self.magnifyTarget, let event = (event as LoomInputEvent).platformEvent, self.surfaceTakes(event: event) else { return false }
            magnifyTarget.deliver(event)
            return true
        }
        libraries.linkValue = { [weak self] in self?.captionState.link($0) }
        screen.platformView.onHostPointerMove = { [weak self] point in
            guard let self else { return }
            captionHover.move(target: point.flatMap { self.view.linkTarget(at: $0) }, view: view, interactions: captionState.interactions, value: captionState.link)
        }
        screen.externalScroll = { [weak self] event in
            guard let self, captionArguments?.interaction.presentation.inTransition == true else { return false }
            view.parentHost?.deliver(event)
            return true
        }
        screen.onEvent = { [weak self] name, arguments in
            guard let self, !handleCaptionEvent(name, arguments) else { return }
            onEvent?(name, arguments)
        }
    }

    var currentEvent: PlatformInputEvent? {
        (screen.platformView.menuEvent as LoomInputEvent?)?.platformEvent ?? Platform.current.input.currentEvent
    }

    private func surfaceTakes(_ point: CGPoint) -> Bool {
        surfaceTakes(local: screen.platformView.point(point, fromHost: screen.platformView.parentHost))
    }

    private func surfaceTakes(local: CGPoint) -> Bool {
        screen.platformView.interactiveRegion(at: local)?.id == "surface"
    }

    private func surfaceTakes(event: PlatformInputEvent) -> Bool {
        surfaceTakes(local: screen.platformView.point(event.locationInWindow, fromHost: nil))
    }

    func layout() {
        performBatchUpdates {
            if bounds.size != viewport {
                viewport = bounds.size
                handle("resizeChrome", [.double(viewport.width), .double(viewport.height), .double(System.backingScale)])
            }
            if captionState.value != nil, bounds.width != captionState.width {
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
        if screen.platformView.dispatch(name, arguments), screen.platformView.hasPendingUpdate { commit() }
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
        screen.set(slot, value)
    }

    func beginBatchUpdates() {
        batchDepth += 1
    }

    func endBatchUpdates() {
        guard batchDepth > 0 else { return }
        batchDepth -= 1
        if batchDepth == 0, needsCommit {
            needsCommit = false
            screen.platformView.updateNow()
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
        screen.platformView.updateNow()
    }
}
