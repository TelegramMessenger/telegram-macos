import LoomSignalBridge
import PlatformServices
import Foundation
import ChatCore
import ChatInputPanel
import StoryViewerPolicy
import ColorPalette
import TelegramCore
import SwiftSignalKit
import InputTextView
import InputView
import FeatureNavigation
import HiddenChats
import InputDataUI
import LoomApp
import TelegramContext
import TelegramTheme
import TelegramUtils
import FoundationUtils

final class StoryInputBar {
    let kind: StoryInputKind
    private var screen: LoomEmbeddedScreen!
    private(set) var arguments: StoryArguments?
    private(set) var story: StoryContentItem?
    private var published: Value?
    private static let stats = LoomShape.builder(["hasStory", "seenCount", "reactedCount", "forwardCount",
                                                  "sharable", "hasOwnReaction", "reaction", "reactionAnimated", "wideInput", "emojiState", "seen"])
    private var seenAvatars: (any LoomPeerAvatarSource)?
    private var seenPeerIds: [EnginePeer.Id] = []
    private var viewerPeers: [EnginePeer] = []
    private var reaction: (value: MessageReaction.Reaction, fields: Value)?
    private var reactionFrames: [EmojiFrameRegistration] = []
    private var reactionSerial = 0
    private(set) var reactionAnimated = false
    private var composer: StoryInputComposer?
    private var recordings: [StoryRecorderOverlayWindowController] = []
    var activeRect: CGRect?
    var onAttached: () -> Void = {}
    var onLike: (StoryReactionAction?, CGRect) -> Void = { _, _ in }
    var stage: (x: CGFloat, width: CGFloat) = (0, 0)

    var view: any LoomPageView { screen.platformView }
    var window: HandlerWindow? { screen.platformView.window as? HandlerWindow }
    var bounds: CGRect { screen.platformView.bounds }
    var frame: CGRect {
        get { screen.platformView.frame }
        set { screen.platformView.frame = newValue }
    }

    init?(kind: StoryInputKind, frame frameRect: NSRect) {
        self.kind = kind
        guard let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return nil }
        let source = LoomChainedImageSource(
            .matching { [weak self] name in self?.seenAvatars?.handles(name) == true },
            fallback: nil,
            localTransforms: { [weak self] name in self?.seenAvatars?.appliesTransforms(name) == true },
            load: { [weak self] name, size, scale, options, update in
                self?.seenAvatars?.loadImage(name, size: size, scale: scale, options: options, update: update)
            }
        )
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "stories.viewer.input", bundle: .module),
            environment: environment,
            account: nil,
            frame: frameRect,
            images: source,
            media: { [weak self] element, _ in
                self?.nativeControl(for: element.image)
            }
        ) else {
            return nil
        }
        self.screen = screen
        screen.platformView.layer?.masksToBounds = false
        screen.platformView.allowsHitTest = { [weak self] point in
            guard let self, let activeRect = self.activeRect else { return true }
            return activeRect.contains(point) || self.composer?.contextContainer.hitTest(point) != nil
        }
        screen.platformView.onWindowChange = { [weak self] change in
            guard case let .attachment(window) = change, let self else { return }
            for controller in self.recordings { controller.setAttached(window is HandlerWindow) }
            if window != nil { self.onAttached() }
        }
        if kind == .reply || kind == .liveStream {
            composer = StoryInputComposer(bar: self, isLive: kind == .liveStream)
        }
        screen.onEvent = { [weak self] name, values in
            self?.handle(name, values)
        }
        refresh(animated: false)
    }

    func updateRecordingState(_ state: StoryInteraction.State, animated: Bool) {
        guard let arguments else { return }
        let recording = recordings.last.flatMap { $0.removing ? nil : $0 }
        if let recorder = state.inputRecording {
            guard recording == nil, let parent = arguments.context.hostWindow as? HandlerWindow,
                  let overlay = StoryRecorderOverlayWindowController(bar: self, recorder: recorder, arguments: arguments, parent: parent, animated: animated) else { return }
            recordings.append(overlay)
        } else if let recording {
            recording.remove(animated: animated) { [weak self, weak recording] in
                self?.recordings.removeAll { $0 === recording }
                self?.showRecordings()
            }
        }
        showRecordings()
    }

    private func showRecordings() {
        screen.handle("showRecordings", [.list(recordings.map { .string($0.key) })])
    }

    private func nativeControl(for name: String) -> LoomNativeControl? {
        if name == "storyInput:field", let composer {
            return composer.field
        }
        if name == "storyInput:context" { return composer?.contextHolder }
        if let recording = recordings.first(where: { $0.key == name }) { return recording.hudControl }
        if name == "storyInput:sendAs", let holder = composer?.sendAsHolder {
            return holder
        }
        return nil
    }

    private func handle(_ name: String, _ values: [Value]) {
        guard let arguments, let story else {
            return
        }
        switch name {
        case "like":
            like(.init(item: .builtin("❤️".withoutColorizer), fromRect: nil), resetIfNeeded: true)
        case "premium":
            let context = arguments.context
            context.showPremium(theme: darkAppearance)
        case "likePanel":
            arguments.actions?.showLikePanel(story)
        case _ where composer != nil:
            composer?.handle(name, values)
        case "viewsMenu":
            showViewersMenu()
        case "more":
            if let items = arguments.actions?.storyContextMenu(story) {
                let anchor = controlAnchor(id: "mine.more")
                if let event = (screen.platformView.menuEvent as LoomInputEvent?)?.platformEvent ?? Platform.current.input.currentEvent ?? anchor.centeredMenuEvent() {
                    StoryViewerLoomMenus.show(items, event: event, for: anchor)
                }
            }
        case "delete":
            arguments.actions?.deleteStory(story)
        case "viewers":
            arguments.actions?.showViewers(story)
        case "share":
            arguments.actions?.share(story)
        case "repost":
            arguments.actions?.repost(story)
        default:
            break
        }
    }

    private func showViewersMenu() {
        guard let arguments else {
            return
        }
        let peers = viewerPeers
        let data: Value = .record(["peers": .list(peers.enumerated().map { index, peer in
            .record(["index": .int(index), "name": .string(peer._asPeer().displayTitle)])
        })])
        let items = LoomMenuHost.items(StoryViewerLoomMenus.name, bundle: .module, data: data, handler: "viewers", custom: { fields in
            guard let index = fields["index"]?.asInt, peers.indices.contains(index), let title = fields["title"]?.asString else { return [] }
            let peer = peers[index]
            return [StoriesHooks.makeSeenPeerMenuItem(title, peer, arguments.context, {
                arguments.actions?.openPeerInfo(peer.id, nil)
            })]
        }, pick: { _ in })
        guard !items.isEmpty else { return }
        let anchor = controlAnchor(id: "mine.views")
        guard let event = (screen.platformView.menuEvent as LoomInputEvent?)?.platformEvent ?? Platform.current.input.currentEvent ?? anchor.centeredMenuEvent() else { return }
        LoomMenuHost.present(items, event: event, for: anchor, presentation: darkAppearance.colors)
    }

    func controlAnchor(id: String) -> LoomPresentationHost {
        screen.platformView.popoverAnchor(frame: controlFrame(id: id), slot: id)
    }

    private func controlFrame(id: String) -> CGRect { inputFrame(id: id) ?? screen.platformView.pageRect(id: id) ?? bounds }

    func inputFrame(id: String) -> CGRect? {
        guard id == "reply.action" || id == "reply.attach" || id == "reply.like" || id == "live.action" || id == "live.like" else { return nil }
        let path = id.split(separator: ".")
        guard case let .record(bar)? = screen.application.value(of: "bar"), bar["ready"]?.isTruthy == true,
              case let .record(mode)? = bar[String(path[0])],
              let frame = StoryStagePlacement.rect(mode[String(path[1])]) else { return nil }
        return frame.offsetBy(dx: CGFloat(mode["shift"]?.asDouble ?? 0), dy: 0)
    }

    func show(_ action: String, anchor id: String) {
        guard let story else { return }
        let anchor = controlAnchor(id: id)
        guard let event = (screen.platformView.menuEvent as LoomInputEvent?)?.platformEvent ?? Platform.current.input.currentEvent ?? anchor.centeredMenuEvent() else { return }
        let items = LoomMenuHost.items(StoryViewerLoomMenus.name, bundle: .module, data: .record(["hasPeer": .bool(story.peerId != nil), "folders": .bool(!Platform.current.filePanels.choosesFoldersWithFiles)]), handler: action) { [weak composer] pick in
            composer?.handle(pick.text, [])
        }
        guard !items.isEmpty else { return }
        let colors = action == "attach" ? darkAppearance.colors : darkPalette
        let menu = LoomMenuHost.menu(items, presentation: action == "copyLinkMenu" ? nil : colors, betterInside: action == "attach")
        StoryViewerLoomMenus.prepare(menu)
        LoomMenuHost.present(menu, event: event, for: anchor)
    }

    func composerPlan(_ name: String, result: String, _ arguments: [Value]) -> Value? {
        guard screen.handle(name, arguments) else { return nil }
        return screen.application.value(of: result)
    }

    func publish(_ data: Value) {
        guard data != published else { return }
        published = data
        _ = screen.handle("update", [.string(kind.rawValue), data])
    }

    func animateAppearing() {
        _ = screen.handle("animateAppearing", [])
    }

    private func refresh(animated: Bool, state: StoryInteraction.State? = nil) {
        if composer != nil { return publish(.null) }
        guard kind == .channel || kind == .mine else {
            return publish(.string(story?.peer?._asPeer().compactDisplayTitle ?? ""))
        }
        let state = state ?? arguments?.interaction.presentation
        if let story, kind == .channel, let state {
            updateReaction(story, state: state, animated: animated)
        }
        if kind == .mine, let arguments {
            let hiddenChats = HiddenChatsContext.context(for: arguments.context.account).current
            let visible = story?.storyItem.views?.seenPeers.filter { hiddenChats.allowsActivity(from: $0.id) } ?? []
            let ids = visible.map { $0.id }
            if ids != seenPeerIds {
                seenPeerIds = ids
                viewerPeers = visible
                let avatars = seenAvatars ?? LoomPeerAvatars.make(account: arguments.context.account, fallback: nil, placeholderFont: { _ in .avatar(14) })
                seenAvatars = avatars
                avatars.replacePeers(visible.reversed().map { $0._asPeer() })
            }
        }
        publishStats(state)
    }

    private func publishStats(_ state: StoryInteraction.State?) {
        let views = story?.storyItem.views
        publish(Self.stats.make(.bool(story != nil), views?.seenCount.loomValue ?? .null, views?.reactedCount.loomValue ?? .null,
                                views?.forwardCount.loomValue ?? .null,
                                .bool(story?.sharable == true), .bool(story?.storyItem.myReaction != nil), reactionValue,
                                .bool(reactionAnimated), .bool(state?.wideInput == true), .int(Int(state?.emojiState.rawValue ?? 0)),
                                seenPeerIds.reversed().map { LoomPeerAvatars.name($0) }.loomValue))
    }

    func setArguments(_ arguments: StoryArguments?, groupId: EnginePeer.Id?) {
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

    func updateInputText(_ state: ChatTextInputState, prevState: ChatTextInputState) {
        composer?.updateInputText(state, prevState: prevState)
    }

    func updateInputState(animated: Bool) {
        composer?.updateInputState(animated: animated)
    }

    func installInputStateUpdate(_ f: ((StoryInputState) -> Void)?) {
        composer?.install(f)
    }

    func resetInputView() {
        composer?.resetInputView()
    }

    func updateInputContext(_ helper: InputContextHelper, result: ChatPresentationInputQueryResult?, animated: Bool) {
        composer?.updateInputContext(helper, result: result, animated: animated)
    }

    func like(_ like: StoryReactionAction, resetIfNeeded: Bool) {
        guard kind == .channel || kind == .reply, let arguments, let story else {
            return
        }
        let state = arguments.interaction.presentation
        let selected = storyLikeSelection(current: story.storyItem.myReaction, picked: like.item.reaction, resetIfNeeded: resetIfNeeded)
        arguments.actions?.like(selected, state)
        if let selected {
            setReaction(selected, state: state, appear: true, animated: true)
        }
        onLike(selected.map { _ in like }, screen.platformView.convert(controlFrame(id: likeId), to: nil))
        if kind == .reply {
            composer?.updateInputState(animated: true)
        } else {
            publishStats(state)
        }
    }

    var hasReaction: Bool {
        reaction != nil
    }

    var reactionValue: Value {
        reaction?.fields ?? .null
    }

    private var likeId: String { kind == .reply ? "reply.like" : "channel.like" }
    var likeAnchor: LoomPresentationHost { controlAnchor(id: likeId) }

    func updateReaction(_ story: StoryContentItem, state: StoryInteraction.State, animated: Bool) {
        if let value = story.storyItem.myReaction, !state.wideInput {
            if reaction?.value != value {
                setReaction(value, state: state, appear: false, animated: animated)
            }
        } else if reaction != nil {
            reaction = nil
            reactionAnimated = animated
        }
    }

    private func setReaction(_ value: MessageReaction.Reaction, state: StoryInteraction.State, appear: Bool, animated: Bool) {
        guard let arguments else { return }
        reactionSerial += 1
        reactionAnimated = animated
        let animation = state.reactions?.reactions.first { $0.value == value }, liked = value == .defaultStoryLike
        let frames: EmojiFrameRegistration? = if case let .custom(fileId) = value {
            EmojiFrames.register(fileId: fileId, context: arguments.context)
        } else {
            (appear ? animation?.activateAnimation : animation?.selectAnimation).flatMap { EmojiFrames.register(file: $0._parse(), context: arguments.context) }
        }
        reactionFrames = reactionFrames.suffix(3) + [frames].compactMap { $0 }
        reaction = frames == nil && !liked ? nil : (value, ["key": .string("\(reactionSerial)"), "media": .string(liked ? "" : frames?.key ?? ""), "appear": .bool(appear), "color": .string(theme.colors.accent.storyInputHex)])
    }

    var text: InputEditingSession? {
        composer?.field.textView
    }

    var input: LoomFocusTarget? {
        composer?.field.textView.responder
    }

    func showActionError(_ reason: String, name: String = "") {
        if kind == .reply { _ = screen.handle("actionError", [.string(reason), .string(name)]) }
    }

}
