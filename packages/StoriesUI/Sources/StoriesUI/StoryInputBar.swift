import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatUI
import InputTextView
import InputView
import InputDataUI
import LoomCore
import LoomUI
import Localization
import ShortPeerRow
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats
import FoundationUtils

final class StoryInputBar: NSView, StoryInput {
    let kind: StoryInputKind
    private var screen: LoomEmbeddedScreen?
    private(set) var arguments: StoryArguments?
    private(set) var story: StoryContentItem?
    private var notice: StoryInputNoticeControl?
    private(set) var model: StoryInputModel
    private var published: StoryInputModel?
    let store = StoryInputImageStore()
    private let images = LoomImagePipeline()
    private let avatarsDisposable = MetaDisposable()
    private var seenPeerIds: [PeerId] = []
    private var seenPeers: [Peer] = []
    private var viewerPeers: [Peer] = []
    let token = UUID().uuidString
    private var avatarsRevision = 0
    private var anchors: [String: StoryInputAnchor] = [:]
    private(set) var likeView: StoryInputLikeView?
    private var composer: StoryInputComposer?
    var activeRect: CGRect?

    init(kind: StoryInputKind, frame frameRect: NSRect) {
        self.kind = kind
        self.model = StoryInputModel(kind: kind)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        if kind == .premiumRequired {
            notice = StoryInputNoticeControl(frame: .zero)
        }
        if kind == .channel || kind == .reply {
            likeView = StoryInputLikeView(frame: NSMakeRect(0, 0, 50, 50))
        }
        if kind == .reply || kind == .liveStream {
            composer = StoryInputComposer(bar: self, isLive: kind == .liveStream)
            model.isReady = false
        }
        guard kind != .bot, let environment = InputDataUIHooks.shared.loomEnvironment(darkAppearance) else {
            return
        }
        let store = self.store
        images.register(StoryInputLoomLibrary.imagePrefix) { name, _, _, deliver in
            deliver(store.image(name), true)
            return nil
        }
        for icon in StoryInputIcon.icons(for: kind) {
            model.icons[icon] = store.install(icon)
        }
        let screen = LoomEmbeddedScreen(
            .bundled(id: StoryInputLoomLibrary.documentId, bundle: .module),
            environment: environment,
            account: nil,
            frame: frameRect.size.bounds,
            images: images,
            media: { [weak self] element, _ in
                self?.nativeControl(for: element.style.image)
            }
        )
        guard let screen else {
            return
        }
        screen.view.autoresizingMask = [.width, .height]
        screen.view.layer?.masksToBounds = false
        addSubview(screen.view)
        if let composer {
            addSubview(composer.contextContainer)
        }
        self.screen = screen
        screen.onEvent = { [weak self] name, values in
            self?.handle(name, values)
        }
        publish()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        avatarsDisposable.dispose()
    }

    override var isFlipped: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let activeRect, let superview else {
            return super.hitTest(point)
        }
        guard activeRect.contains(convert(point, from: superview)) else {
            return nil
        }
        return super.hitTest(point)
    }

    private func nativeControl(for name: String) -> LoomNativeControl? {
        if name == StoryInputLoomLibrary.noticeMedia, let notice {
            return notice
        }
        if name == StoryInputLoomLibrary.likeMedia, let likeView {
            return likeView
        }
        if name == StoryInputLoomLibrary.fieldMedia, let composer {
            return composer.field
        }
        if name == StoryInputLoomLibrary.sendAsMedia, let holder = composer?.sendAsHolder {
            return holder
        }
        return nil
    }

    private func handle(_ name: String, _ values: [Value]) {
        if let composer {
            composer.handle(name)
            return
        }
        guard let arguments, let story else {
            return
        }
        switch name {
        case "views":
            if model.mine.viewsEnabled {
                arguments.showViewers(story)
            } else {
                showViewersMenu()
            }
        case "viewsMenu":
            showViewersMenu()
        case "more":
            show(arguments.storyContextMenu(story), anchor: "mine.more")
        case "delete":
            arguments.deleteStory(story)
        case "viewers":
            arguments.showViewers(story)
        case "share":
            if story.sharable {
                arguments.share(story)
            }
        case "repost":
            if story.sharable {
                arguments.repost(story)
            }
        case "like":
            like(.init(item: .builtin("❤️".withoutColorizer), fromRect: nil), resetIfNeeded: true)
        case "likePanel":
            if let likeView {
                arguments.showLikePanel(likeView, story)
            }
        default:
            break
        }
    }

    private func showViewersMenu() {
        guard let arguments else {
            return
        }
        let menu = ContextMenu(presentation: AppMenu.Presentation.current(darkAppearance.colors))
        for peer in viewerPeers {
            menu.addItem(storyInputSeenPeerItem(peer, context: arguments.context, callback: { peerId in
                arguments.openPeerInfo(peerId, nil)
            }))
        }
        show(menu, anchor: "mine.views")
    }

    func controlAnchor(id: String) -> StoryInputAnchor {
        let anchor = anchors[id] ?? StoryInputAnchor(frame: .zero)
        anchors[id] = anchor
        if let rect = composer?.anchorRect(id) {
            anchor.frame = rect
        } else if let screen, let element = screen.view.element(id: id) {
            anchor.frame = screen.view.convert(screen.view.rect(of: element), to: self)
        } else {
            anchor.frame = bounds
        }
        if anchor.superview !== self {
            addSubview(anchor)
        }
        return anchor
    }

    func show(_ menu: ContextMenu?, anchor id: String) {
        guard let menu, let screen else {
            return
        }
        let anchor = controlAnchor(id: id)
        guard let event = screen.view.menuEvent ?? NSApp.currentEvent ?? centerEvent(of: anchor) else {
            return
        }
        AppMenu.show(menu: menu, event: event, for: anchor)
    }

    private func centerEvent(of view: NSView) -> NSEvent? {
        guard let window = view.window else {
            return nil
        }
        let point = view.convert(NSMakePoint(view.bounds.midX, view.bounds.midY), to: nil)
        return NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
    }

    func publishReply(value: Value) {
        model.reply = value
        model.isReady = true
        publish()
    }

    func publishLive(value: Value) {
        model.live = value
        model.isReady = true
        publish()
    }

    private func publish() {
        guard model != published else {
            return
        }
        published = model
        _ = screen?.handle("update", [model.value])
    }

    private func refresh(animated: Bool, state: StoryInteraction.State? = nil) {
        switch kind {
        case .premiumRequired:
            refreshNotice()
        case .mine:
            refreshMine()
        case .channel:
            refreshChannel(animated: animated, state: state)
        default:
            break
        }
        publish()
    }

    private func refreshChannel(animated: Bool, state: StoryInteraction.State?) {
        guard let story else {
            return
        }
        model.channel = StoryInputChannelModel.make(story: story, previous: model.channel)
        guard let arguments, let likeView else {
            return
        }
        let state = state ?? arguments.interaction.presentation
        likeView.update(story, state: state, context: arguments.context, animated: animated)
        model.channel.hasReaction = likeView.hasReaction
        model.channel.glyph = state.wideInput ? (state.emojiState == .emoji ? .emoji : .stickers) : .like
    }

    private func refreshMine() {
        guard let story, let arguments else {
            return
        }
        let views = story.storyItem.views
        let seenCount = views?.seenCount ?? 0
        model.mine.views = L.story.myInputViews(seenCount)
        model.mine.viewsEnabled = views.map { $0.seenCount > 3 || $0.seenCount == 0 } ?? false

        let hiddenChats = HiddenChatsContext.context(for: arguments.context.account).current
        let visible = views?.seenPeers.filter { hiddenChats.allowsActivity(from: $0.id) } ?? []
        let ids = visible.reversed().map { $0.id }
        if ids != seenPeerIds {
            seenPeerIds = ids
            seenPeers = visible.reversed().map { $0._asPeer() }
            viewerPeers = visible.map { $0._asPeer() }
            reloadAvatars(context: arguments.context)
        }

        let reacted = views?.reactedCount ?? 0
        model.mine.likes = reacted != 0 ? L.story.myInputLikes(reacted) : ""
    }

    private func reloadAvatars(context: any AccountContextProtocol) {
        let previous = model.mine.avatars
        if !previous.isEmpty {
            store.remove(name: previous)
        }
        model.mine.avatars = ""
        avatarsDisposable.set(nil)
        guard !seenPeers.isEmpty else {
            model.mine.avatarsWidth = 0
            return
        }
        model.mine.avatarsWidth = StoryInputSeenAvatars.width(count: seenPeers.count)
        let ids = seenPeerIds
        avatarsDisposable.set((StoryInputSeenAvatars.signal(context: context, peers: seenPeers) |> deliverOnMainQueue).start(next: { [weak self] image in
            guard let self, self.seenPeerIds == ids, let image else {
                return
            }
            self.avatarsRevision += 1
            let name = StoryInputLoomLibrary.imagePrefix + "seen:\(self.token):\(self.avatarsRevision)"
            let stale = self.model.mine.avatars
            self.store.set(image, name: name)
            if !stale.isEmpty {
                self.store.remove(name: stale)
            }
            self.model.mine.avatars = name
            self.publish()
        }))
    }

    private func refreshNotice() {
        guard let notice, let story, let context = arguments?.context else {
            return
        }
        let text = StoryInputNotice.attributedText(peerTitle: story.peer?._asPeer().compactDisplayTitle ?? "", context: context)
        notice.update(text, width: frame.width, interactions: LinkHooks.shared.globalLinkExecutor())
        model.noticeSize = notice.frame.size
    }

    var reservesStageInset: CGFloat {
        kind.reservesStageInset
    }

    func setArguments(_ arguments: StoryArguments?, groupId: PeerId?) {
        self.arguments = arguments
        if let composer {
            composer.setArguments(arguments, groupId: groupId)
            return
        }
        refresh(animated: false)
    }

    func update(_ story: StoryContentItem, animated: Bool) {
        self.story = story
        if let composer {
            composer.updateStory(animated: animated)
            return
        }
        refresh(animated: animated)
    }

    func updateState(_ state: StoryInteraction.State, animated: Bool) {
        if let composer {
            composer.updateState(state, animated: animated)
        } else if kind == .channel {
            refresh(animated: animated, state: state)
        }
    }

    func updateInputText(_ state: ChatTextInputState, prevState: ChatTextInputState, animated: Bool) {
        composer?.updateInputText(state, prevState: prevState)
    }

    func updateInputState(animated: Bool) {
        if let composer {
            composer.updateInputState(animated: animated)
            return
        }
        guard kind != .bot, let superview else {
            return
        }
        updateInputSize(size: NSMakeSize(superview.frame.width, 30), animated: animated)
    }

    func installInputStateUpdate(_ f: ((StoryInputState) -> Void)?) {
        composer?.install(f)
    }

    func resetInputView() {
        composer?.resetInputView()
    }

    func updateInputContext(with result: ChatPresentationInputQueryResult?, context: InputContextHelper, animated: Bool) {
        composer?.updateInputContext(with: result, context: context, animated: animated)
    }

    func like(_ like: StoryReactionAction, resetIfNeeded: Bool) {
        guard kind == .channel || kind == .reply, let arguments, let story, let likeView else {
            return
        }
        let state = arguments.interaction.presentation
        if story.storyItem.myReaction == like.item.reaction || (resetIfNeeded && story.storyItem.myReaction != nil) {
            arguments.like(nil, state)
        } else {
            arguments.like(like.item.reaction, state)
            likeView.react(like, state: state, context: arguments.context)
        }
        if kind == .reply {
            composer?.refreshLayout(animated: true)
        } else {
            model.channel.hasReaction = likeView.hasReaction
            publish()
        }
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
    }

    var isFirstResponder: Bool {
        composer?.isFirstResponder ?? false
    }

    var text: UITextView? {
        composer?.field.textView
    }

    var input: NSTextView? {
        composer?.field.textView.inputView
    }

    var actionAnchor: NSView? {
        kind == .reply ? controlAnchor(id: "reply.action") : nil
    }

}

final class StoryInputAnchor: Control {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func mouseInside() -> Bool {
        guard let window else { return false }
        return NSPointInRect(convert(window.mouseLocationOutsideOfEventStream, from: nil), bounds)
    }
}
